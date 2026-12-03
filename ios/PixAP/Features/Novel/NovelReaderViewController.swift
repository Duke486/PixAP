import PixAPCore
import SwiftUI
import UIKit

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

struct NovelRenderedPage: Identifiable, Equatable {
    let id: Int
    let pixivPageNumber: Int
    let blocks: [NovelRenderBlock]
}

// MARK: - Novel Reader ViewModel

@MainActor
final class NovelReaderViewModel: ObservableObject {
    let novelId: Int
    @Published var novel: PixivNovel?
    @Published var webData: PixivNovelWebResponse?
    @Published var allBlocks: [NovelRenderBlock] = []
    @Published var renderedPages: [NovelRenderedPage] = []
    @Published var chapters: [NovelChapterAnchor] = []
    @Published var viewportSize: CGSize = CGSize(width: 390, height: 844)

    @Published var isLoading = true
    @Published var errorMessage: String?
    private var hasLoadedOnce = false
    private var isLoadInFlight = false
    private var pixivExplicitPageCount = 1

    // Reader Typography & Mode
    @Published var fontSize: Double
    @Published var lineSpacing: Double
    @Published var fontFamily: String
    @Published var readingMode: String // "scroll" | "paged" | "paged_two_col"
    @Published var readerTheme: NovelReaderTheme
    @Published var marginPreset: NovelMarginPreset
    @Published var isBoldText: Bool
    @Published var firstLineIndent: Bool
    @Published var keepScreenAwake: Bool
    // 用户决策：小说阅读器支持双语对照阅读模式（译文+原文逐段对照），统一使用阅读器字体族并适配单/双栏分页。
    @Published var isBilingualMode: Bool
    @Published var currentPageIndex: Int = 0
    /// `false` = Novel Detail surface (cover, tags, caption, TOC, Start Reading);
    /// `true` = Pure immersive reading surface (prose only, Apple Books theme & chrome).
    @Published var isReadingModeActive: Bool

    private enum ExtraPrefKeys {
        static let theme = "pixap.novel.reader.theme"
        static let lastDayTheme = "pixap.novel.reader.lastDayTheme"
        static let margin = "pixap.novel.reader.margin"
        static let bold = "pixap.novel.reader.bold"
        static let firstLineIndent = "pixap.novel.reader.firstLineIndent"
        static let keepScreenAwake = "pixap.novel.reader.keepScreenAwake"
    }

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
    private let initialPageOverride: Int?

    var isCloudMarked: Bool { cloudMarkedPage != nil }

    // Lazy Series TOC (fetched only when the user opens the Directory sheet)
    @Published var seriesEpisodes: [PixivNovel] = []
    @Published var seriesNextURL: String?
    @Published var isLoadingSeriesTOC = false
    private var didLoadSeriesTOC = false

    var resolvedSeriesId: Int? {
        if let sid = novel?.series.id, sid > 0 { return sid }
        if let sid = webData?.seriesId, sid > 0 { return sid }
        return nil
    }

    var resolvedSeriesTitle: String? {
        let raw = novel?.series.title ?? webData?.seriesTitle
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    func loadSeriesTOCIfNeeded() async {
        guard let sid = resolvedSeriesId, !didLoadSeriesTOC, !isLoadingSeriesTOC else { return }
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
        for block in page.blocks {
            switch block {
            case let .chapter(id, title, _):
                let text = (showTranslation ? translatedChapters[id] : nil) ?? title
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            case let .prose(id, _, plain):
                let text = (showTranslation ? translatedBlocks[id] : nil) ?? plain
                let collapsed = text
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !collapsed.isEmpty {
                    return String(collapsed.prefix(48))
                }
            case let .pixivImage(_, illustId, _, _):
                return "[插画 #\(illustId)]"
            case .uploadedImage:
                return "[插图]"
            case .pageBreak:
                continue
            }
        }
        return ""
    }

    // AI Translation (supports Standard streaming & Advanced Story-Bible "小本子" mode)
    @Published var showTranslation = false
    @Published var isTranslating = false
    @Published var translatedTitle: String?
    @Published var translatedSeriesTitle: String?
    @Published var translatedCaption: String?
    @Published var translatedTags: [String: String] = [:]
    @Published var translatedChapters: [Int: String] = [:]
    @Published var translatedBlocks: [Int: String] = [:]
    private var userManuallyDisabledTranslation = false
    private var requestedHeaderTranslation = false
    private var requestedChapterIDs: Set<Int> = []
    private var completedProseBlockIDs: Set<Int> = []
    private var activeProseBlockIDs: Set<Int> = []
    private var activeProseHandle: TranslationHandle?
    private var proseTranslationGeneration: UInt64 = 0
    private var translationHandles: [TranslationHandle] = []
    private var lastTranslationAdvancedMode: Bool = false
    private var lastProseEmitTimeByBlock: [Int: CFAbsoluteTime] = [:]

    private static let scrollSettleDebounceNs: UInt64 = 320_000_000
    private static let progressSaveDebounceNs: UInt64 = 550_000_000
    private static let proseStreamEmitIntervalSec: CFAbsoluteTime = 0.18
    private static let lookBehindProseBlocks = 1
    private static let lookAheadProseBlocks = 2
    private static let maxWindowProseBlocks = 6

    init(
        novelId: Int,
        preloadedNovel: PixivNovel?,
        startInReader: Bool = false,
        initialPage: Int? = nil
    ) {
        self.novelId = novelId
        self.novel = preloadedNovel
        self.isReadingModeActive = startInReader
        self.didEnterReadingSession = startInReader
        self.initialPageOverride = initialPage
        let settings = PixAPRuntime.shared.settings
        self.fontSize = settings.novelFontSize
        self.lineSpacing = settings.novelLineSpacing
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
        let defaults = UserDefaults.standard
        self.readerTheme = NovelReaderTheme(persistedRawValue: defaults.string(forKey: ExtraPrefKeys.theme))
        self.marginPreset = NovelMarginPreset(rawValue: defaults.string(forKey: ExtraPrefKeys.margin) ?? "") ?? .standard
        self.isBoldText = defaults.bool(forKey: ExtraPrefKeys.bold)
        self.firstLineIndent = defaults.bool(forKey: ExtraPrefKeys.firstLineIndent)
        self.keepScreenAwake = defaults.bool(forKey: ExtraPrefKeys.keepScreenAwake)
        self.isBilingualMode = settings.novelBilingualMode
    }

    deinit {
        scrollDebounceTask?.cancel()
        progressSaveDebounceTask?.cancel()
        cloudMarkerTask?.cancel()
        activeProseHandle?.cancel()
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
            var blocks = currentLeftPage?.blocks ?? []
            if let right = currentRightPage {
                blocks.append(contentsOf: right.blocks)
            }
            return blocks
        }
        return allBlocks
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
        guard allBlocks.count > 1 else { return 0.0 }
        let idx = allBlocks.firstIndex(where: { $0.id >= lastVisibleBlockID }) ?? 0
        return Double(idx) / Double(allBlocks.count - 1)
    }

    func syncIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isReadingModeActive && keepScreenAwake
    }

    func updateViewportSize(_ newSize: CGSize) {
        guard newSize.width > 100, newSize.height > 100 else { return }
        let changed = abs(newSize.width - viewportSize.width) > 24 || abs(newSize.height - viewportSize.height) > 24
        guard changed || (renderedPages.isEmpty && !allBlocks.isEmpty) else { return }
        viewportSize = newSize
        rebuildRenderedPages(preservingPosition: true)
    }

    func rebuildRenderedPages(preservingPosition: Bool) {
        guard !allBlocks.isEmpty else {
            renderedPages = []
            currentPageIndex = 0
            return
        }
        let anchorBlockID: Int?
        if preservingPosition {
            if isPagedMode, let firstBlock = currentLeftPage?.blocks.first {
                anchorBlockID = firstBlock.id
            } else if lastVisibleBlockID > 0 {
                anchorBlockID = lastVisibleBlockID
            } else {
                anchorBlockID = nil
            }
        } else {
            anchorBlockID = nil
        }

        let twoCol = isTwoColumnSpreadActive(for: viewportSize)
        let isWide = UIDevice.current.isPadOrMac
        let hPad = marginPreset.horizontalPadding(isPadOrMac: isWide)
        let usableWidth: CGFloat
        if twoCol {
            let spreadMaxW = min(viewportSize.width, 1280)
            usableWidth = max(240, (spreadMaxW - hPad * 2 - 52) / 2.0)
        } else {
            usableWidth = max(240, min(viewportSize.width, 740) - hPad * 2)
        }
        let usableHeight = max(280, viewportSize.height - (twoCol ? 140 : 155))
        let charsPerLine = max(12.0, Double(usableWidth) / (fontSize * 1.05))
        let lineHeightPt = fontSize * max(1.25, lineSpacing)
        let linesPerPage = max(7.0, Double(usableHeight) / lineHeightPt)
        // Slight headroom so SwiftUI text never clips or forces vertical scroll inside a normal text page.
        let lineBudget = max(6.5, linesPerPage * 0.86)

        var pages: [NovelRenderedPage] = []
        var currentBlocks: [NovelRenderBlock] = []
        var usedLines: Double = 0
        var pixivPage = 1
        // Reserve space for the title/author header on page 0.
        var headerPenalty: Double = 4.2

        func commitPage() {
            guard !currentBlocks.isEmpty else { return }
            pages.append(NovelRenderedPage(id: pages.count, pixivPageNumber: pixivPage, blocks: currentBlocks))
            currentBlocks.removeAll(keepingCapacity: true)
            usedLines = 0
            headerPenalty = 0
        }

        let bilingualActive = showTranslation && isBilingualMode

        func estimateLines(for block: NovelRenderBlock) -> Double {
            switch block {
            case .chapter(let id, let title, _):
                let primaryTitle = (showTranslation ? translatedChapters[id] : nil) ?? title
                let wrapped = max(1.0, ceil(Double(max(1, primaryTitle.count)) / max(8.0, charsPerLine * 0.78)))
                let base = wrapped * 1.45 + 1.4
                if bilingualActive {
                    let origWrapped = max(1.0, ceil(Double(max(1, title.count)) / max(8.0, charsPerLine * 0.92)))
                    return base + origWrapped * 0.95 + 0.45
                }
                return base
            case .pageBreak:
                return 0
            case .prose(let id, _, let plain):
                let primaryText = (showTranslation ? translatedBlocks[id] : nil) ?? plain
                let text = NovelTypography.formatProse(primaryText, firstLineIndent: firstLineIndent)
                let lines = text.components(separatedBy: "\n")
                var total = 0.0
                for line in lines {
                    let c = max(1, line.count)
                    total += ceil(Double(c) / charsPerLine)
                }
                if bilingualActive {
                    // Reserve vertical budget for paragraph-by-paragraph interleaved original prose
                    // rendered beneath each translated paragraph with a 2pt left accent bar.
                    let origFontSize = max(12.0, fontSize - 2.0)
                    let origCharsPerLine = max(12.0, Double(max(180, usableWidth - 12)) / (origFontSize * 1.05))
                    let origFormatted = NovelTypography.formatProse(plain, firstLineIndent: false)
                    let origLines = origFormatted.components(separatedBy: "\n")
                    var origTotal = 0.0
                    for line in origLines {
                        let c = max(1, line.count)
                        origTotal += ceil(Double(c) / origCharsPerLine)
                    }
                    let origLineHeightPt = origFontSize * max(1.2, lineSpacing - 0.05)
                    let scale = origLineHeightPt / max(14.0, lineHeightPt)
                    let pairCount: Int
                    if let translated = translatedBlocks[id] {
                        let pairs = NovelProseBlockRow.bilingualPairs(translated: translated, original: plain)
                        pairCount = max(1, pairs.count)
                    } else {
                        let nonEmptyOrig = origLines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
                        pairCount = max(1, nonEmptyOrig)
                    }
                    // Each pair adds 5pt gap between translation & original, plus 12pt between pairs.
                    let perPairSpacingPt = Double(pairCount) * 5.0 + Double(max(0, pairCount - 1)) * 12.0
                    let spacingLines = perPairSpacingPt / max(14.0, lineHeightPt)
                    total += origTotal * scale + spacingLines + 0.6
                }
                return total + 0.9
            case .pixivImage, .uploadedImage:
                return max(8.0, lineBudget * 0.62)
            }
        }

        for block in allBlocks {
            if case let .pageBreak(_, pageNum) = block {
                commitPage()
                pixivPage = max(pixivPage + 1, pageNum)
                continue
            }
            let cost = estimateLines(for: block)
            let effectiveBudget = max(4.0, lineBudget - headerPenalty)
            if !currentBlocks.isEmpty && (usedLines + cost) > effectiveBudget {
                commitPage()
            }
            currentBlocks.append(block)
            usedLines += cost
        }
        commitPage()

        if pages.isEmpty {
            pages = [NovelRenderedPage(id: 0, pixivPageNumber: 1, blocks: allBlocks)]
        }
        renderedPages = pages

        if let anchor = anchorBlockID,
           let matchedIdx = pages.firstIndex(where: { $0.blocks.contains(where: { $0.id >= anchor }) }) {
            currentPageIndex = twoCol ? (matchedIdx - (matchedIdx % 2)) : matchedIdx
        } else {
            let clamped = min(max(0, currentPageIndex), pages.count - 1)
            currentPageIndex = twoCol ? (clamped - (clamped % 2)) : clamped
        }
    }

    func load(force: Bool = false) async {
        if !force && (hasLoadedOnce || isLoadInFlight) {
            return
        }
        isLoadInFlight = true
        defer { isLoadInFlight = false }
        isLoading = true
        errorMessage = nil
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
            self.novel = detailNovel
            self.webData = web
            self.hasLoadedOnce = true

            let segments = NovelMarkupParser.parseSegments(from: web)
            self.chapters = NovelMarkupParser.extractChapters(from: segments)
            self.allBlocks = Self.buildBlocks(from: segments, includePageDividers: true)
            self.pixivExplicitPageCount = max(1, NovelMarkupParser.splitPages(from: segments).count)
            self.rebuildRenderedPages(preservingPosition: false)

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

            // Reset sliding retention timer for this novel's (or series') Story Bible cache on every open
            TranslationService.shared.touchNovelMemory(
                novelId: detailNovel.id,
                seriesId: detailNovel.series.id ?? web.seriesId
            )

            // Restore saved reading position from explicit cloud-marker jump or `NovelViewerPersist.db`
            if let overridePage = initialPageOverride, overridePage > 0 {
                self.hasLocalProgress = true
                self.cloudMarkedPage = overridePage
                self.jumpToPixivPageNumber(overridePage)
            } else if let saved = try? PixAPRuntime.shared.novelViewerStore.offset(forNovelId: novelId) {
                let savedVal = Int(saved.offset.rounded())
                if savedVal > 0 {
                    self.hasLocalProgress = true
                }
                if savedVal > 0 {
                    if allBlocks.contains(where: { $0.id == savedVal }) {
                        self.lastVisibleBlockID = savedVal
                        self.targetScrollBlockID = savedVal
                        if isPagedMode {
                            self.rebuildRenderedPages(preservingPosition: true)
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
            self.isLoading = false
            self.checkCloudMarkerInBackground()
            // Auto-start AI translation when opening the novel detail page if enabled in Settings.
            if !userManuallyDisabledTranslation && TranslationService.shared.canTranslate {
                lastTranslationAdvancedMode = TranslationService.shared.settings.novelAdvancedTranslationEnabled
                showTranslation = true
                if isBilingualMode && isPagedMode {
                    rebuildRenderedPages(preservingPosition: true)
                }
                scheduleViewportTranslation(immediate: true)
            }
        } catch {
            self.errorMessage = error.localizedDescription
            self.isLoading = false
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

    func persistTypography(repaginate: Bool = false) {
        let s = PixAPRuntime.shared.settings
        if abs(s.novelFontSize - fontSize) > 0.001 {
            s.novelFontSize = fontSize
        }
        if abs(s.novelLineSpacing - lineSpacing) > 0.001 {
            s.novelLineSpacing = lineSpacing
        }
        if s.novelReaderFontFamily != fontFamily {
            s.novelReaderFontFamily = fontFamily
        }
        if s.novelReadingMode != readingMode {
            s.novelReadingMode = readingMode
        }
        if s.novelBilingualMode != isBilingualMode {
            s.novelBilingualMode = isBilingualMode
        }
        let defaults = UserDefaults.standard
        defaults.set(readerTheme.rawValue, forKey: ExtraPrefKeys.theme)
        if readerTheme != .night {
            defaults.set(readerTheme.rawValue, forKey: ExtraPrefKeys.lastDayTheme)
        }
        defaults.set(marginPreset.rawValue, forKey: ExtraPrefKeys.margin)
        defaults.set(isBoldText, forKey: ExtraPrefKeys.bold)
        defaults.set(firstLineIndent, forKey: ExtraPrefKeys.firstLineIndent)
        defaults.set(keepScreenAwake, forKey: ExtraPrefKeys.keepScreenAwake)
        syncIdleTimer()
        if repaginate {
            rebuildRenderedPages(preservingPosition: true)
        }
    }

    func selectFont(_ choice: NovelFontChoice) {
        let fontMgr = NovelFontManager.shared
        if fontMgr.isInstalled(choice) || fontMgr.isReactivating(choice) {
            fontFamily = choice.rawValue
            PixAPHaptics.selection()
            persistTypography(repaginate: false)
            if !fontMgr.isInstalled(choice) {
                fontMgr.reactivateIfNeeded(choice)
            }
            return
        }
        PixAPHaptics.impact(.light)
        fontMgr.ensureInstalled(choice) { [weak self] success in
            guard let self, success else { return }
            self.fontFamily = choice.rawValue
            self.persistTypography(repaginate: false)
        }
    }

    func toggleDayNightTheme() {
        PixAPHaptics.selection()
        if readerTheme == .night {
            let saved = UserDefaults.standard.string(forKey: ExtraPrefKeys.lastDayTheme)
            let restored = NovelReaderTheme(persistedRawValue: saved)
            readerTheme = restored == .night ? .sepia : restored
        } else {
            UserDefaults.standard.set(readerTheme.rawValue, forKey: ExtraPrefKeys.lastDayTheme)
            readerTheme = .night
        }
        persistTypography(repaginate: false)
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
                NativeHUD.showInfo("请先在「更多 → 翻译」中启用翻译")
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
        fontSize = 17.0
        lineSpacing = 1.65
        fontFamily = "system"
        readerTheme = .auto
        marginPreset = .standard
        isBoldText = false
        firstLineIndent = false
        persistTypography(repaginate: true)
        NativeHUD.showInfo("已恢复默认排版")
    }

    func enterReading(jumpToChapter chapter: NovelChapterAnchor? = nil) {
        didEnterReadingSession = true
        isReadingModeActive = true
        syncIdleTimer()
        if let chapter {
            jumpToChapter(chapter)
        }
        if showTranslation {
            scheduleViewportTranslation(immediate: true)
        }
    }

    func exitReadingToDetail() {
        saveLocalReadingProgress()
        pauseActiveProseTranslation()
        isReadingModeActive = false
        syncIdleTimer()
    }

    func adjustFontSize(delta: Double) {
        let next = min(max(fontSize + delta, 12.0), 32.0)
        guard abs(next - fontSize) > 0.001 else { return }
        fontSize = next
        PixAPHaptics.selection()
        persistTypography(repaginate: isPagedMode)
    }

    @discardableResult
    func goToPreviousPage() -> Bool {
        guard isPagedMode, currentPageIndex > 0 else { return false }
        let step = spreadPageStep
        let target = max(0, currentPageIndex - step)
        currentPageIndex = isTwoColumnSpreadActive ? (target - (target % 2)) : target
        if let firstBlock = currentLeftPage?.blocks.first {
            lastVisibleBlockID = firstBlock.id
        }
        PixAPHaptics.selection()
        saveLocalReadingProgress()
        return true
    }

    @discardableResult
    func goToNextPage() -> Bool {
        let step = spreadPageStep
        guard isPagedMode, currentPageIndex + step < totalPages else { return false }
        let target = min(totalPages - 1, currentPageIndex + step)
        currentPageIndex = isTwoColumnSpreadActive ? (target - (target % 2)) : target
        if let firstBlock = currentLeftPage?.blocks.first {
            lastVisibleBlockID = firstBlock.id
        }
        PixAPHaptics.selection()
        saveLocalReadingProgress()
        return true
    }

    func jumpToRenderedPageIndex(_ index: Int) {
        guard !renderedPages.isEmpty else { return }
        let clamped = min(max(0, index), renderedPages.count - 1)
        currentPageIndex = isTwoColumnSpreadActive ? (clamped - (clamped % 2)) : clamped
        if let firstBlock = currentLeftPage?.blocks.first {
            lastVisibleBlockID = firstBlock.id
        }
        saveLocalReadingProgress()
        if showTranslation {
            scheduleViewportTranslation(immediate: true)
        }
    }

    func scrubProgress(fraction: Double) {
        let clamped = min(max(0.0, fraction), 1.0)
        if isPagedMode {
            let idx = Int((clamped * Double(max(0, totalPages - 1))).rounded())
            jumpToRenderedPageIndex(idx)
        } else if !allBlocks.isEmpty {
            let idx = Int((clamped * Double(max(0, allBlocks.count - 1))).rounded())
            let blockID = allBlocks[idx].id
            lastVisibleBlockID = blockID
            targetScrollBlockID = blockID
            saveLocalReadingProgress()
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

    func toggleBookmark(isPrivate: Bool = false) async {
        guard var current = novel else { return }
        let nextState = !current.isBookmarked
        current.isBookmarked = nextState
        current.totalBookmarks += nextState ? 1 : -1
        novel = current
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: current.id,
                bookmarked: nextState,
                restrict: isPrivate ? "private" : "public"
            )
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(nextState ? (isPrivate ? "已悄悄收藏" : "已收藏小说") : "已取消收藏")
        } catch {
            current.isBookmarked = !nextState
            current.totalBookmarks += nextState ? -1 : 1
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
        guard !isLoading, !allBlocks.isEmpty, (didEnterReadingSession || isReadingModeActive) else { return }
        progressSaveDebounceTask?.cancel()
        progressSaveDebounceTask = nil
        let blockID: Int
        if isPagedMode {
            blockID = currentLeftPage?.blocks.first?.id ?? max(0, lastVisibleBlockID)
            if currentPageIndex > 0 { hasLocalProgress = true }
        } else {
            blockID = max(0, lastVisibleBlockID)
            if blockID > 1 { hasLocalProgress = true }
        }
        guard blockID > 0 else { return }
        try? PixAPRuntime.shared.novelViewerStore.saveOffset(Double(blockID), forNovelId: novelId)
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
               let pageIdx = renderedPages.firstIndex(where: { $0.blocks.contains(where: { $0.id == bid }) }) {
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
            if let idx = renderedPages.firstIndex(where: { $0.pixivPageNumber >= oneBasedPage }) {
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

    func jumpToPageNumber(_ oneBasedPage: Int) {
        if isPagedMode {
            jumpToRenderedPageIndex(oneBasedPage - 1)
        } else {
            jumpToPixivPageNumber(oneBasedPage)
        }
    }

    func toggleAITranslation() {
        PixAPHaptics.selection()
        guard TranslationService.shared.isFeatureAvailable else { return }
        if !TranslationService.shared.canTranslate {
            isTranslating = false
            NativeHUD.showInfo("请先在「更多 → 翻译」中启用翻译")
            return
        }
        if showTranslation {
            userManuallyDisabledTranslation = true
            showTranslation = false
            pauseActiveProseTranslation()
            if isPagedMode {
                rebuildRenderedPages(preservingPosition: true)
            }
            NativeHUD.showInfo("已切换为原文")
            return
        }
        userManuallyDisabledTranslation = false
        let currentAdv = TranslationService.shared.settings.novelAdvancedTranslationEnabled
        if currentAdv != lastTranslationAdvancedMode {
            // User toggled Standard <-> Advanced in Settings: re-resolve prose under the active mode.
            translatedBlocks.removeAll()
            completedProseBlockIDs.removeAll()
            lastTranslationAdvancedMode = currentAdv
        }
        showTranslation = true
        if isPagedMode {
            rebuildRenderedPages(preservingPosition: true)
        }
        scheduleViewportTranslation(immediate: true)
        NativeHUD.showInfo(isTranslating ? "正在翻译当前内容…" : "已切换为译文")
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
            if let title = novel?.title, !title.isEmpty {
                let h = TranslationService.shared.translate(text: title, priority: .critical, context: ctx) { [weak self] res in
                    if case let .translated(out, _) = res { self?.translatedTitle = out }
                }
                translationHandles.append(h)
            }
            if let stitle = novel?.series.title, !stitle.isEmpty {
                let h = TranslationService.shared.translate(text: stitle, priority: .high, context: ctx) { [weak self] res in
                    if case let .translated(out, _) = res { self?.translatedSeriesTitle = out }
                }
                translationHandles.append(h)
            }
            if let caption = novel?.caption, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
                guard official.isEmpty else { continue }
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
                        self?.translatedChapters[id] = out
                    }
                }
                translationHandles.append(h)
            }
        }

        // 3) Body prose blocks strictly bounded to the settled viewport window
        let allDisplayedProse: [(id: Int, text: String)] = displayedBlocks.compactMap { block in
            if case let .prose(id, _, plain) = block, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (id, plain)
            }
            return nil
        }
        let windowSlice = targetProseWindow(from: allDisplayedProse)
        let candidateProse = windowSlice.filter { !completedProseBlockIDs.contains($0.id) }

        guard !candidateProse.isEmpty else {
            if activeProseHandle == nil || activeProseBlockIDs.isSubset(of: completedProseBlockIDs) {
                activeProseHandle = nil
                activeProseBlockIDs.removeAll()
                isTranslating = false
            }
            return
        }

        let targetIDs = Set(candidateProse.map(\.id))
        // If an active stream is already translating the current viewport window, keep it running.
        if activeProseHandle != nil && isTranslating && !activeProseBlockIDs.isDisjoint(with: targetIDs) {
            return
        }

        proseTranslationGeneration &+= 1
        let generation = proseTranslationGeneration
        isTranslating = true
        lastTranslationAdvancedMode = TranslationService.shared.settings.novelAdvancedTranslationEnabled
        let metadata = NovelTranslationMetadata(
            novelId: novel?.id ?? novelId,
            seriesId: novel?.series.id ?? webData?.seriesId,
            seriesTitle: novel?.series.title ?? webData?.seriesTitle,
            title: novel?.title ?? "",
            caption: novel?.caption ?? "",
            tags: novel?.tags.map(\.name) ?? [],
            isR18: novel?.isR18 ?? false
        )

        activeProseHandle?.cancel()
        activeProseHandle = nil
        activeProseBlockIDs = targetIDs
        var finishedSynchronously = false
        let handle = TranslationService.shared.translateNovelBlocks(
            candidateProse,
            metadata: metadata,
            onBlockUpdate: { [weak self] blockID, text, isFinal in
                guard let self, self.proseTranslationGeneration == generation else { return }
                let now = CFAbsoluteTimeGetCurrent()
                if isFinal {
                    self.lastProseEmitTimeByBlock.removeValue(forKey: blockID)
                    self.translatedBlocks[blockID] = text
                    self.completedProseBlockIDs.insert(blockID)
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
                self.activeProseHandle = nil
                self.activeProseBlockIDs.removeAll()
                self.isTranslating = false
                // Only fill remaining untranslated blocks if still inside the settled viewport window
                if self.showTranslation, self.scrollDebounceTask == nil {
                    let latestProse: [(id: Int, text: String)] = self.displayedBlocks.compactMap { block in
                        if case let .prose(id, _, plain) = block, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            return (id, plain)
                        }
                        return nil
                    }
                    let remaining = self.targetProseWindow(from: latestProse)
                        .filter { !self.completedProseBlockIDs.contains($0.id) }
                    if !remaining.isEmpty {
                        self.translateVisibleContentIfNeeded()
                    }
                }
            }
        )
        if !finishedSynchronously && proseTranslationGeneration == generation {
            activeProseHandle = handle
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
        activeProseBlockIDs.removeAll()
        isTranslating = false
    }

    func cancelTranslations() {
        proseTranslationGeneration &+= 1
        scrollDebounceTask?.cancel()
        scrollDebounceTask = nil
        activeProseHandle?.cancel()
        activeProseHandle = nil
        activeProseBlockIDs.removeAll()
        for h in translationHandles { h.cancel() }
        translationHandles.removeAll()
        requestedHeaderTranslation = false
        requestedChapterIDs.removeAll()
        completedProseBlockIDs.removeAll()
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
                    NativeHUD.showSuccess("已保存到访达目录")
                    return
                }
                try await PhotosAlbumSaver.saveImageData(data, fileName: fileName, albumName: "PixAP")
                NativeHUD.showSuccess("图片已保存到相册")
            } catch {
                NativeHUD.showError("保存失败：\(error.localizedDescription)")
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
                    case let .pageJump(n): return "[跳转至第 \(n) 页]"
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

final class NovelReaderViewController: UIViewController {
    private let viewModel: NovelReaderViewModel
    private let startWithSettingsSheet: Bool
    private var hostingController: UIHostingController<NovelReaderRootView>?
    private var commentsTransition: PadBottomGlassSheetTransition?

    init(
        novelId: Int,
        preloadedNovel: PixivNovel? = nil,
        startInReader: Bool = false,
        initialPage: Int? = nil,
        startWithSettingsSheet: Bool = false
    ) {
        self.viewModel = NovelReaderViewModel(
            novelId: novelId,
            preloadedNovel: preloadedNovel,
            startInReader: startInReader,
            initialPage: initialPage
        )
        self.startWithSettingsSheet = startWithSettingsSheet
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

        let rootView = NovelReaderRootView(
            viewModel: viewModel,
            initialShowSettingsSheet: startWithSettingsSheet,
            onClose: { [weak self] in self?.handleClose() },
            onOpenAuthor: { [weak self] userId in self?.openAuthor(userId) },
            onOpenSeries: { [weak self] seriesId in self?.openSeries(seriesId) },
            onOpenNovel: { [weak self] nextId in self?.switchToNovel(nextId) },
            onOpenArtwork: { [weak self] illustId in self?.openArtwork(illustId) },
            onOpenTag: { [weak self] tag in self?.openNovelTag(tag) },
            onOpenComments: { [weak self] in self?.presentComments() },
            onShare: { [weak self] in self?.shareNovel() }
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
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        viewModel.syncIdleTimer()
        if viewModel.showTranslation && !viewModel.isLoading {
            viewModel.scheduleViewportTranslation(immediate: true)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        UIApplication.shared.isIdleTimerDisabled = false
        viewModel.saveLocalReadingProgress()
        if isMovingFromParent || isBeingDismissed || (navigationController?.isBeingDismissed ?? false) {
            viewModel.cancelTranslations()
        } else {
            viewModel.pauseActiveProseTranslation()
        }
    }

    // MARK: - Mac Catalyst & Hardware Keyboard Shortcuts

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: "关闭阅读器", action: #selector(handleClose), input: UIKeyCommand.inputEscape, modifierFlags: []),
            UIKeyCommand(title: "上一页 / 上一话", action: #selector(handlePreviousKey), input: UIKeyCommand.inputLeftArrow, modifierFlags: []),
            UIKeyCommand(title: "下一页 / 下一话", action: #selector(handleNextKey), input: UIKeyCommand.inputRightArrow, modifierFlags: []),
            UIKeyCommand(title: "收藏小说", action: #selector(handleBookmarkKey), input: "l", modifierFlags: .command),
            UIKeyCommand(title: "同步云端书签", action: #selector(handleSavePositionKey), input: "s", modifierFlags: .command),
            UIKeyCommand(title: "增大字号", action: #selector(handleIncreaseFontKey), input: "+", modifierFlags: .command),
            UIKeyCommand(title: "减小字号", action: #selector(handleDecreaseFontKey), input: "-", modifierFlags: .command),
        ]
    }

    @objc private func handleClose() {
        viewModel.saveLocalReadingProgress()
        viewModel.cancelTranslations()
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handlePreviousKey() {
        if viewModel.goToPreviousPage() {
            return
        }
        if let prev = viewModel.webData?.seriesNavigation?.prevNovel, prev.viewable {
            switchToNovel(prev.id)
        }
    }

    @objc private func handleNextKey() {
        if viewModel.goToNextPage() {
            return
        }
        if let next = viewModel.webData?.seriesNavigation?.nextNovel, next.viewable {
            switchToNovel(next.id)
        }
    }

    @objc private func handleBookmarkKey() {
        Task { await viewModel.toggleBookmark(isPrivate: false) }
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
        let vc = UserProfileViewController(userId: userId)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.enableSystemEdgeSwipeBack()
        nav.modalPresentationStyle = .overFullScreen
        present(nav, animated: true)
    }

    private func openSeries(_ seriesId: Int) {
        let vc = NovelSeriesViewController(seriesId: seriesId)
        navigationController?.pushViewController(vc, animated: true)
    }

    private func switchToNovel(_ nextId: Int) {
        viewModel.saveLocalReadingProgress()
        let keepReading = viewModel.isReadingModeActive
        viewModel.cancelTranslations()
        let vc = NovelReaderViewController(novelId: nextId, preloadedNovel: nil, startInReader: keepReading)
        if let nav = navigationController {
            var stack = nav.viewControllers
            if !stack.isEmpty { stack.removeLast() }
            stack.append(vc)
            nav.setViewControllers(stack, animated: true)
        }
    }

    private func openArtwork(_ illustId: Int) {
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
                    NativeHUD.showError("无法打开插画 #\(illustId)")
                }
            }
        }
    }

    private func openNovelTag(_ tag: String) {
        let vc = NovelSearchResultViewController(keyword: tag)
        navigationController?.pushViewController(vc, animated: true)
    }

    private func presentComments() {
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
        let link = "https://www.pixiv.net/novel/show.php?id=\(viewModel.novelId)"
        let title = viewModel.novel?.title ?? "Pixiv 小说"
        let av = UIActivityViewController(activityItems: ["\(title)\n\(link)"], applicationActivities: nil)
        if let pop = av.popoverPresentationController {
            pop.sourceView = view
            pop.sourceRect = CGRect(x: view.bounds.midX, y: 72, width: 1, height: 1)
        }
        present(av, animated: true)
    }
}

// MARK: - SwiftUI Reader Surface

private struct NovelReaderRootView: View {
    @ObservedObject var viewModel: NovelReaderViewModel
    @ObservedObject private var fontManager = NovelFontManager.shared
    var initialShowSettingsSheet: Bool = false
    let onClose: () -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenSeries: (Int) -> Void
    let onOpenNovel: (Int) -> Void
    let onOpenArtwork: (Int) -> Void
    let onOpenTag: (String) -> Void
    let onOpenComments: () -> Void
    let onShare: () -> Void

    @State private var showSettingsSheet = false
    @State private var showTOCSheet = false
    @State private var tocSelectedTab = 0 // 0=目录(系列+章节), 1=页面, 2=书签
    @State private var pendingExternalURL: URL?
    @State private var chromeHidden = false
    @State private var pageTurnFeedback: String?
    @State private var pageTurnFeedbackTask: Task<Void, Never>?
    @State private var isScrubbingProgress = false
    @State private var scrubFraction: Double = 0
    @State private var screenBrightness: Double = 0.5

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
        ZStack(alignment: .top) {
            activeBackgroundColor
                .ignoresSafeArea()

            if viewModel.isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在载入小说…")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.errorMessage {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 30))
                        .foregroundStyle(.secondary)
                    Text("加载失败")
                        .font(.headline)
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("重试") {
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

            if let feedback = pageTurnFeedback, viewModel.isReadingModeActive, chromeHidden {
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
        .preferredColorScheme(viewModel.isReadingModeActive ? viewModel.readerTheme.preferredColorScheme : nil)
        .task {
            screenBrightness = readCurrentScreenBrightness()
            await viewModel.load()
            if initialShowSettingsSheet {
                showSettingsSheet = true
            }
        }
        .onDisappear {
            viewModel.cancelTranslations()
        }
        .sheet(isPresented: $showSettingsSheet) {
            readerTypographySheet
                .presentationDetents([.height(UIDevice.current.isPadOrMac ? 450 : 470), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .height(UIDevice.current.isPadOrMac ? 450 : 470)))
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
        .alert(
            "打开外部链接",
            isPresented: Binding(
                get: { pendingExternalURL != nil },
                set: { if !$0 { pendingExternalURL = nil } }
            ),
            presenting: pendingExternalURL
        ) { url in
            Button("打开") {
                UIApplication.shared.open(url)
            }
            Button("取消", role: .cancel) {}
        } message: { url in
            Text(url.absoluteString)
        }
    }

    private var topFloatingChrome: some View {
        let isWide = UIDevice.current.isPadOrMac
        return HStack(spacing: 8) {
            Button {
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
                let titleText = (viewModel.showTranslation ? viewModel.translatedTitle : nil) ?? novel.title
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
                            Text(isActive ? "译文" : "AI 译")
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
                .accessibilityLabel(isActive ? "切换为原文" : "开启翻译")
                .accessibilityValue(isActive ? "已开启" : "已关闭")
            }

            HStack(spacing: 2) {
                if viewModel.isReadingModeActive {
                    Button {
                        Task { await viewModel.toggleCloudMarker() }
                    } label: {
                        Group {
                            if viewModel.isUpdatingCloudMarker {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: viewModel.isCloudMarked ? "bookmark.fill" : "bookmark")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(viewModel.isCloudMarked ? Color.accentColor : .primary)
                            }
                        }
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isUpdatingCloudMarker)
                    .contextMenu {
                        let lang = PixAPRuntime.shared.settings.language
                        let curPage = viewModel.currentOneBasedPage()
                        Button {
                            Task { await viewModel.syncCloudMarker(page: curPage) }
                        } label: {
                            Label(
                                String(
                                    format: PixAPL10n.text("novel_cloud_marker_sync_page", language: lang, fallback: "同步云端书签到第 %d 页"),
                                    curPage
                                ),
                                systemImage: "bookmark.fill"
                            )
                        }
                        if let markedPage = viewModel.cloudMarkedPage {
                            if markedPage != curPage {
                                Button {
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
                    Button {
                        Task { await viewModel.toggleBookmark(isPrivate: false) }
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
                            Label((viewModel.novel?.isBookmarked ?? false) ? "取消收藏" : "公开收藏", systemImage: "heart")
                        }
                        if !(viewModel.novel?.isBookmarked ?? false) {
                            Button {
                                Task { await viewModel.toggleBookmark(isPrivate: true) }
                            } label: {
                                Label("悄悄收藏（私密）", systemImage: "lock")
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

    /// Ergonomic Apple Books-style bottom floating Liquid Glass reader dock (thumb-reachable).
    private var bottomReaderDock: some View {
        let isPadLandscape = UIDevice.current.isPadOrMac && viewModel.viewportSize.width >= 720 && viewModel.viewportSize.width > viewModel.viewportSize.height
        let displayFraction = isScrubbingProgress ? scrubFraction : viewModel.readingProgressFraction
        let percent = Int((displayFraction * 100).rounded())
        let progressText = viewModel.isPagedMode
            ? "\(pageRangeLabel) · \(percent)%"
            : "\(percent)%"

        return VStack(spacing: 8) {
            // Scrubber + Page Arrows
            HStack(spacing: 10) {
                if viewModel.isPagedMode {
                    Button {
                        if viewModel.goToPreviousPage() { showPageTurnHUD() }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(viewModel.currentPageIndex > 0 ? .primary : .tertiary)
                            .frame(width: 32, height: 32)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.currentPageIndex <= 0)
                }

                Slider(
                    value: Binding(
                        get: { isScrubbingProgress ? scrubFraction : viewModel.readingProgressFraction },
                        set: { newVal in
                            scrubFraction = newVal
                            if viewModel.isPagedMode {
                                viewModel.scrubProgress(fraction: newVal)
                            }
                        }
                    ),
                    in: 0...1
                ) { editing in
                    isScrubbingProgress = editing
                    if !editing {
                        viewModel.scrubProgress(fraction: scrubFraction)
                    } else {
                        scrubFraction = viewModel.readingProgressFraction
                    }
                }
                .tint(.accentColor)

                Text(progressText)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()

                if viewModel.isPagedMode {
                    let canGoNext = viewModel.currentPageIndex + viewModel.spreadPageStep < viewModel.totalPages
                    Button {
                        if viewModel.goToNextPage() { showPageTurnHUD() }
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
            .padding(.horizontal, 14)

            // Quick Action Row
            HStack(spacing: 4) {
                dockActionButton(
                    icon: "list.bullet",
                    label: "目录",
                    isActive: false
                ) {
                    showTOCSheet = true
                }

                dockActionButton(
                    icon: viewModel.readerTheme == .night ? "sun.max.fill" : "moon.fill",
                    label: viewModel.readerTheme == .night ? "日间" : "纯黑",
                    isActive: viewModel.readerTheme == .night
                ) {
                    viewModel.toggleDayNightTheme()
                }

                if isPadLandscape {
                    dockActionButton(
                        icon: viewModel.isTwoColumnSpreadActive ? "rectangle.split.2x1.fill" : "rectangle.split.2x1",
                        label: viewModel.isTwoColumnSpreadActive ? "双栏" : "单栏",
                        isActive: viewModel.isTwoColumnSpreadActive
                    ) {
                        viewModel.toggleTwoColumnSpread()
                    }
                }

                dockActionButton(
                    icon: "textformat.size",
                    label: "排版",
                    isActive: showSettingsSheet
                ) {
                    showSettingsSheet = true
                }

                dockActionButton(
                    icon: "bubble.left.and.bubble.right",
                    label: "评论",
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
                                Text((viewModel.hasLocalProgress || viewModel.isCloudMarked) ? "继续阅读" : "开始阅读")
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
                                Label("章节目录", systemImage: "list.bullet")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("共 \(viewModel.chapters.count) 章")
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

    private var readerScrollContent: some View {
        GeometryReader { geo in
            let size = geo.size
            let isTwoColSpread = viewModel.isTwoColumnSpreadActive(for: size)
            Group {
                if viewModel.isPagedMode {
                    pagedReadingSurface(size: size, isTwoColumn: isTwoColSpread)
                } else {
                    verticalScrollReadingSurface
                }
            }
            .onAppear {
                viewModel.updateViewportSize(size)
            }
            .onChange(of: size) { _, nextSize in
                viewModel.updateViewportSize(nextSize)
            }
            .onChange(of: viewModel.currentPageIndex) { _, _ in
                viewModel.saveLocalReadingProgress()
                viewModel.scheduleViewportTranslation(immediate: true)
            }
            .onChange(of: viewModel.readingMode) { _, _ in
                viewModel.rebuildRenderedPages(preservingPosition: true)
                viewModel.saveLocalReadingProgress()
                viewModel.scheduleViewportTranslation(immediate: true)
            }
        }
    }

    /// Smooth continuous vertical scroll reader.
    private var verticalScrollReadingSurface: some View {
        let theme = viewModel.readerTheme
        let hPad = viewModel.marginPreset.horizontalPadding(isPadOrMac: UIDevice.current.isPadOrMac)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Color.clear.frame(height: 58)

                    if let novel = viewModel.novel {
                        readerBookTitleHeader(novel: novel, theme: theme)
                    }

                    ForEach(viewModel.allBlocks) { block in
                        renderBlock(block)
                            .id(block.id)
                            .onAppear { viewModel.onBlockAppeared(block.id) }
                            .onDisappear { viewModel.onBlockDisappeared(block.id) }
                    }

                    if let nav = viewModel.webData?.seriesNavigation,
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
                    withAnimation(.easeInOut(duration: 0.2)) {
                        chromeHidden.toggle()
                    }
                }
            }
            .onChange(of: viewModel.targetScrollBlockID) { _, target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(target, anchor: .top)
                }
                viewModel.targetScrollBlockID = nil
            }
        }
    }

    /// Apple Books-grade paginated reader supporting both single-column paging and
    /// iPad / Mac Landscape Two-Column Side-by-Side Book Spreads.
    private func pagedReadingSurface(size: CGSize, isTwoColumn: Bool) -> some View {
        let theme = viewModel.readerTheme
        let hPad = viewModel.marginPreset.horizontalPadding(isPadOrMac: UIDevice.current.isPadOrMac)
        let leftPage = viewModel.currentLeftPage
        let rightPage = isTwoColumn ? viewModel.currentRightPage : nil
        let isFinalSpread: Bool = {
            if let right = rightPage {
                return right.id + 1 >= viewModel.totalPages
            }
            return (leftPage?.id ?? 0) + 1 >= viewModel.totalPages
        }()

        return ZStack {
            VStack(spacing: 0) {
                // Subtle running book header: only shown in immersive mode (when top chrome is hidden)
                // and after page 1 so page 1 never shows duplicate titles.
                if chromeHidden && (leftPage?.id ?? 0) > 0 {
                    HStack {
                        if let novel = viewModel.novel {
                            Text((viewModel.showTranslation ? viewModel.translatedTitle : nil) ?? novel.title)
                                .font(NovelTypography.swiftUIFont(size: 11.5, family: viewModel.fontFamily, bold: false))
                                .foregroundStyle(theme.secondaryTextColor.opacity(0.75))
                                .lineLimit(1)
                        }
                        Spacer()
                        if isTwoColumn {
                            Text("双栏阅读")
                                .font(NovelTypography.swiftUIFont(size: 11, family: viewModel.fontFamily, bold: false))
                                .foregroundStyle(theme.secondaryTextColor.opacity(0.6))
                        }
                    }
                    .padding(.horizontal, hPad)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                    .frame(maxWidth: isTwoColumn ? 1280 : 740)
                } else {
                    Color.clear.frame(height: chromeHidden ? 14 : 60)
                }

                // Book Page(s) Area
                if isTwoColumn {
                    HStack(alignment: .top, spacing: 0) {
                        if let leftPage {
                            bookPageColumn(
                                page: leftPage,
                                showTitleHeader: leftPage.id == 0,
                                showEndingCards: isFinalSpread && rightPage == nil,
                                theme: theme
                            )
                            .padding(.leading, hPad)
                            .padding(.trailing, 24)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }

                        // Center book spine hairline
                        Rectangle()
                            .fill(theme.secondaryTextColor.opacity(0.18))
                            .frame(width: 0.75)
                            .padding(.vertical, 12)

                        if let rightPage {
                            bookPageColumn(
                                page: rightPage,
                                showTitleHeader: false,
                                showEndingCards: isFinalSpread,
                                theme: theme
                            )
                            .padding(.leading, 24)
                            .padding(.trailing, hPad)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        } else {
                            // End of book right-hand blank page with series navigation / comments
                            VStack(alignment: .leading, spacing: 14) {
                                Spacer(minLength: 24)
                                Text("全篇完")
                                    .font(NovelTypography.swiftUIFont(size: 13, family: viewModel.fontFamily, bold: false))
                                    .foregroundStyle(theme.secondaryTextColor)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                if let nav = viewModel.webData?.seriesNavigation,
                                   (nav.prevNovel != nil || nav.nextNovel != nil) {
                                    seriesNavigationCard(nav)
                                }
                                commentsFooterButton
                                Spacer()
                            }
                            .padding(.leading, 24)
                            .padding(.trailing, hPad)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(maxWidth: 1280, maxHeight: .infinity)
                    .id("spread-\(viewModel.currentPageIndex)-\(fontManager.fontRevision)-\(viewModel.showTranslation)-\(viewModel.isBilingualMode)")
                } else if let leftPage {
                    bookPageColumn(
                        page: leftPage,
                        showTitleHeader: leftPage.id == 0,
                        showEndingCards: isFinalSpread,
                        theme: theme
                    )
                    .padding(.horizontal, hPad)
                    .frame(maxWidth: 740, maxHeight: .infinity, alignment: .topLeading)
                    .id("page-\(viewModel.currentPageIndex)-\(fontManager.fontRevision)-\(viewModel.showTranslation)-\(viewModel.isBilingualMode)")
                }

                // Subtle bottom page number footer (unified reader font)
                HStack {
                    if isTwoColumn {
                        Text("第 \((leftPage?.id ?? 0) + 1) 页")
                            .font(NovelTypography.swiftUIFont(size: 11.5, family: viewModel.fontFamily, bold: false))
                            .foregroundStyle(theme.secondaryTextColor.opacity(0.72))
                        Spacer()
                        if let rightPage {
                            Text("第 \(rightPage.id + 1) 页")
                                .font(NovelTypography.swiftUIFont(size: 11.5, family: viewModel.fontFamily, bold: false))
                                .foregroundStyle(theme.secondaryTextColor.opacity(0.72))
                        } else {
                            Text("共 \(viewModel.totalPages) 页")
                                .font(NovelTypography.swiftUIFont(size: 11.5, family: viewModel.fontFamily, bold: false))
                                .foregroundStyle(theme.secondaryTextColor.opacity(0.72))
                        }
                    } else {
                        Text("第 \((leftPage?.id ?? 0) + 1) / \(viewModel.totalPages) 页")
                            .font(NovelTypography.swiftUIFont(size: 11.5, family: viewModel.fontFamily, bold: false))
                            .foregroundStyle(theme.secondaryTextColor.opacity(0.72))
                        Spacer()
                        Text("\(Int((viewModel.readingProgressFraction * 100).rounded()))%")
                            .font(NovelTypography.swiftUIFont(size: 11.5, family: viewModel.fontFamily, bold: false))
                            .foregroundStyle(theme.secondaryTextColor.opacity(0.72))
                    }
                }
                .padding(.horizontal, hPad)
                .padding(.top, 6)
                .padding(.bottom, chromeHidden ? 14 : 114)
                .frame(maxWidth: isTwoColumn ? 1280 : 740)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { location in
                let w = max(size.width, 1)
                let ratio = location.x / w
                if ratio < 0.22 {
                    if viewModel.goToPreviousPage() {
                        showPageTurnHUD()
                    }
                } else if ratio > 0.78 {
                    if viewModel.goToNextPage() {
                        showPageTurnHUD()
                    }
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        chromeHidden.toggle()
                    }
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { value in
                        // Yield left-edge horizontal drags to system edge swipe-back instead of turning pages.
                        guard value.startLocation.x >= 28 else { return }
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard abs(dx) > abs(dy) * 1.35, abs(dx) >= 40 else { return }
                        if dx < 0 {
                            if viewModel.goToNextPage() {
                                showPageTurnHUD()
                            }
                        } else {
                            if viewModel.goToPreviousPage() {
                                showPageTurnHUD()
                            }
                        }
                    }
            )
        }
    }

    private func bookPageColumn(
        page: NovelRenderedPage,
        showTitleHeader: Bool,
        showEndingCards: Bool,
        theme: NovelReaderTheme
    ) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                if showTitleHeader, let novel = viewModel.novel {
                    readerBookTitleHeader(novel: novel, theme: theme)
                }

                ForEach(page.blocks) { block in
                    renderBlock(block)
                        .onAppear { viewModel.onBlockAppeared(block.id) }
                        .onDisappear { viewModel.onBlockDisappeared(block.id) }
                }

                if showEndingCards {
                    if let nav = viewModel.webData?.seriesNavigation,
                       (nav.prevNovel != nil || nav.nextNovel != nil) {
                        seriesNavigationCard(nav)
                            .padding(.top, 10)
                    }
                    commentsFooterButton
                        .padding(.top, 4)
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func readerBookTitleHeader(novel: PixivNovel, theme: NovelReaderTheme) -> some View {
        let translated = viewModel.showTranslation ? viewModel.translatedTitle : nil
        return VStack(alignment: .leading, spacing: 6) {
            Text(translated ?? novel.title)
                .font(NovelTypography.swiftUIFont(size: min(26, viewModel.fontSize + 5), family: viewModel.fontFamily, bold: true))
                .foregroundStyle(theme.primaryTextColor)
                .textSelection(.enabled)
            if viewModel.showTranslation && viewModel.isBilingualMode,
               let tr = translated,
               tr.trimmingCharacters(in: .whitespacesAndNewlines) != novel.title.trimmingCharacters(in: .whitespacesAndNewlines) {
                Text(novel.title)
                    .font(NovelTypography.swiftUIFont(size: max(12, viewModel.fontSize - 1.5), family: viewModel.fontFamily, bold: false))
                    .foregroundStyle(theme.secondaryTextColor)
                    .textSelection(.enabled)
            }
            Text(novel.user.name)
                .font(NovelTypography.swiftUIFont(size: max(12.5, viewModel.fontSize - 3.5), family: viewModel.fontFamily, bold: false))
                .foregroundStyle(theme.secondaryTextColor)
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

                    if let sid = novel.series.id, sid > 0, let stitle = novel.series.title, !stitle.isEmpty {
                        Button {
                            onOpenSeries(sid)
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
        NovelTagFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
            if novel.isAI {
                Text("AI 生成")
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
            Button("复制标签") {
                UIPasteboard.general.string = tag.name
                NativeHUD.showSuccess("已复制到剪贴板")
            }
            Button("屏蔽标签", role: .destructive) {
                _ = try? PixAPRuntime.shared.muteStore.addBanTag(
                    name: tag.name,
                    translateName: tag.translatedName ?? ""
                )
                NativeHUD.showInfo("已屏蔽标签 #\(tag.name)")
            }
        }
    }

    @ViewBuilder
    private func renderBlock(_ block: NovelRenderBlock) -> some View {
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
                Text("第 \(pageNumber) 页")
                    .font(NovelTypography.swiftUIFont(size: 11.5, family: viewModel.fontFamily, bold: false))
                    .foregroundStyle(viewModel.readerTheme.secondaryTextColor)
                Rectangle().fill(viewModel.readerTheme.secondaryTextColor.opacity(0.22)).frame(height: 0.5)
            }
            .padding(.vertical, 8)

        case let .prose(id, segments, plainText):
            NovelProseBlockRow(
                blockID: id,
                segments: segments,
                plainText: plainText,
                translatedOverride: viewModel.showTranslation ? viewModel.translatedBlocks[id] : nil,
                isBilingualMode: viewModel.isBilingualMode,
                fontSize: viewModel.fontSize,
                lineSpacing: viewModel.lineSpacing,
                fontFamily: viewModel.fontFamily,
                isBoldText: viewModel.isBoldText,
                firstLineIndent: viewModel.firstLineIndent,
                fontRevision: fontManager.fontRevision,
                theme: viewModel.readerTheme
            ) { url in
                if url.scheme == "pixap-novel", url.host == "jump",
                   let pageNum = Int(url.lastPathComponent) {
                    viewModel.jumpToPixivPageNumber(pageNum)
                } else {
                    pendingExternalURL = url
                }
            }

        case let .pixivImage(_, illustId, _, previewURL):
            Button {
                onOpenArtwork(illustId)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    NovelAsyncImageView(source: previewURL, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 180, maxHeight: 380)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    HStack {
                        Label("插画 #\(illustId)", systemImage: "photo")
                        Spacer()
                        Text("轻点查看作品")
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

        case let .uploadedImage(_, _, url):
            VStack(alignment: .trailing, spacing: 6) {
                NovelAsyncImageView(source: url, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 160, maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contextMenu {
                        Button {
                            viewModel.saveUploadedImage(urlString: url)
                        } label: {
                            Label("保存插图", systemImage: "square.and.arrow.down")
                        }
                    }
                Button {
                    viewModel.saveUploadedImage(urlString: url)
                } label: {
                    Label("保存插图", systemImage: "arrow.down.circle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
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
                        Label("上一话", systemImage: "chevron.left")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(prev.title ?? "第 \(prev.contentOrder) 话")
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
                            Text("下一话")
                            Image(systemName: "chevron.right")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        Text(next.title ?? "第 \(next.contentOrder) 话")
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
                Text("查看评论 (\(viewModel.novel?.totalComments ?? 0))")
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

    private var marginPresetBinding: Binding<Int> {
        Binding<Int>(
            get: {
                switch viewModel.marginPreset {
                case .narrow: return 0
                case .standard: return 1
                case .wide: return 2
                }
            },
            set: { idx in
                viewModel.marginPreset = idx == 0 ? .narrow : (idx == 2 ? .wide : .standard)
                viewModel.persistTypography(repaginate: viewModel.isPagedMode)
            }
        )
    }

    private var lineSpacingPresetBinding: Binding<Int> {
        Binding<Int>(
            get: {
                if viewModel.lineSpacing < 1.52 { return 0 }
                if viewModel.lineSpacing > 1.82 { return 2 }
                return 1
            },
            set: { idx in
                viewModel.lineSpacing = idx == 0 ? 1.40 : (idx == 2 ? 1.95 : 1.65)
                viewModel.persistTypography(repaginate: viewModel.isPagedMode)
            }
        )
    }

    private var readingModeTitles: [String] {
        UIDevice.current.isPadOrMac
            ? ["上下滚动", "单栏翻页", "双栏翻页"]
            : ["上下滚动", "左右翻页"]
    }

    private var readingModeBinding: Binding<Int> {
        Binding<Int>(
            get: {
                if UIDevice.current.isPadOrMac {
                    switch viewModel.readingMode {
                    case "paged": return 1
                    case "paged_two_col": return 2
                    default: return 0
                    }
                }
                return viewModel.isPagedMode ? 1 : 0
            },
            set: { idx in
                if UIDevice.current.isPadOrMac {
                    switch idx {
                    case 1: viewModel.readingMode = "paged"
                    case 2: viewModel.readingMode = "paged_two_col"
                    default: viewModel.readingMode = "scroll"
                    }
                } else {
                    viewModel.readingMode = idx == 1 ? "paged" : "scroll"
                }
                viewModel.persistTypography(repaginate: true)
            }
        )
    }

    /// Compact live Apple Books-style reading appearance & typography panel.
    /// Leaves the novel page visible above the sheet so every change previews in real time.
    private var readerTypographySheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack {
                    Text("主题与排版")
                        .font(.system(size: 16, weight: .bold))
                    Spacer()
                    Button {
                        viewModel.resetTypographyDefaults()
                    } label: {
                        Text("恢复默认")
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

                // 2) Font Size (Unified A- / Slider / A+ / Bold Row)
                HStack(spacing: 8) {
                    Button {
                        viewModel.adjustFontSize(delta: -1)
                    } label: {
                        Text("A-")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 40, height: 34)
                            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.fontSize <= 12)

                    Slider(
                        value: $viewModel.fontSize,
                        in: 12...32,
                        step: 1
                    ) { editing in
                        if !editing {
                            viewModel.persistTypography(repaginate: viewModel.isPagedMode)
                        }
                    }
                    .tint(.accentColor)

                    Text("\(Int(viewModel.fontSize))")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 24)

                    Button {
                        viewModel.adjustFontSize(delta: 1)
                    } label: {
                        Text("A+")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 40, height: 34)
                            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.fontSize >= 32)

                    Button {
                        viewModel.isBoldText.toggle()
                        PixAPHaptics.selection()
                        viewModel.persistTypography(repaginate: false)
                    } label: {
                        Text("B")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(viewModel.isBoldText ? Color.white : .primary)
                            .frame(width: 34, height: 34)
                            .background(
                                viewModel.isBoldText ? Color.accentColor : Color(uiColor: .tertiarySystemFill),
                                in: Circle()
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("粗体正文")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // 3) Theme Swatches (5 Eye-Care & OLED Pure Black Themes)
                HStack(spacing: 8) {
                    ForEach(NovelReaderTheme.allCases) { theme in
                        let selected = viewModel.readerTheme == theme
                        Button {
                            viewModel.readerTheme = theme
                            PixAPHaptics.selection()
                            viewModel.persistTypography(repaginate: false)
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(theme.backgroundColor)
                                        .frame(height: 44)
                                    Text("Aa")
                                        .font(NovelTypography.swiftUIFont(size: 15.5, family: viewModel.fontFamily, bold: true))
                                        .foregroundStyle(theme.primaryTextColor)
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            selected ? Color.accentColor : Color.primary.opacity(0.14),
                                            lineWidth: selected ? 2 : 0.75
                                        )
                                )
                                Text(theme.title)
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // 4) Unified Full-Coverage CJK Fonts (with CoreText On-Demand Download on iOS)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        ForEach(NovelFontChoice.allCases) { choice in
                            let selected = viewModel.fontFamily == choice.rawValue
                            let installed = fontManager.isInstalled(choice)
                            let reactivating = fontManager.isReactivating(choice)
                            let dlProgress = fontManager.downloadingProgress[choice]
                            Button {
                                viewModel.selectFont(choice)
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    VStack(spacing: 3) {
                                        Text(choice.previewGlyph)
                                            .font(
                                                installed
                                                    ? NovelTypography.swiftUIFont(size: 19, family: choice.rawValue, bold: false)
                                                    : .system(size: 19, weight: .regular)
                                            )
                                            .foregroundStyle(selected ? Color.accentColor : .primary)
                                        Text(choice.title)
                                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                            .foregroundStyle(selected ? Color.accentColor : .secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(
                                        selected ? Color.accentColor.opacity(0.13) : Color(uiColor: .tertiarySystemFill),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
                                    )

                                    if let progress = dlProgress {
                                        ProgressView(value: progress)
                                            .progressViewStyle(.circular)
                                            .controlSize(.mini)
                                            .padding(4)
                                    } else if !installed && !reactivating {
                                        Image(systemName: "icloud.and.arrow.down")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .padding(5)
                                    }
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    let hasDownloadableFonts = NovelFontChoice.allCases.contains {
                        !fontManager.isInstalled($0) && !fontManager.isReactivating($0)
                    }
                    if hasDownloadableFonts {
                        Text("带云朵图标的字体轻点即可下载")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 2)
                    }
                }
                .padding(10)
                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                // 5) Layout Controls (Line Spacing, Margins, Reading Mode + iPad Two-Column Spread)
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        Text("行距")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        LiquidGlassSegmentedBar(
                            titles: ["紧凑", "标准", "宽松"],
                            selectedIndex: lineSpacingPresetBinding,
                            height: 34
                        )
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(height: 34)
                    }

                    HStack(spacing: 12) {
                        Text("页边距")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        LiquidGlassSegmentedBar(
                            titles: ["窄", "标准", "宽"],
                            selectedIndex: marginPresetBinding,
                            height: 34
                        )
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(height: 34)
                    }

                    HStack(spacing: 12) {
                        Text("翻页")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        LiquidGlassSegmentedBar(
                            titles: readingModeTitles,
                            selectedIndex: readingModeBinding,
                            height: 34
                        )
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(height: 34)
                    }

                    Divider()

                    HStack(spacing: 8) {
                        readerToggleChip(
                            title: "首行缩进",
                            icon: "increase.indent",
                            isOn: viewModel.firstLineIndent
                        ) {
                            viewModel.firstLineIndent.toggle()
                            PixAPHaptics.selection()
                            viewModel.persistTypography(repaginate: viewModel.isPagedMode)
                        }

                        readerToggleChip(
                            title: "屏幕常亮",
                            icon: "sun.max.trianglebadge.exclamationmark",
                            isOn: viewModel.keepScreenAwake
                        ) {
                            viewModel.keepScreenAwake.toggle()
                            PixAPHaptics.selection()
                            viewModel.persistTypography(repaginate: false)
                        }

                        if viewModel.canShowAITranslate {
                            readerToggleChip(
                                title: "双语对照",
                                icon: "rectangle.split.1x2",
                                isOn: viewModel.isBilingualMode
                            ) {
                                viewModel.toggleBilingualMode()
                            }
                            .accessibilityIdentifier("novel-reader-bilingual-toggle")
                        }
                    }
                }
                .padding(12)
                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
    }

    private func readerToggleChip(title: String, icon: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(isOn ? Color.accentColor : .primary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(
                isOn ? Color.accentColor.opacity(0.14) : Color(uiColor: .tertiarySystemFill),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var tocSheet: some View {
        let hasSeries = viewModel.resolvedSeriesId != nil
        let hasChapters = !viewModel.chapters.isEmpty
        return NavigationStack {
            VStack(spacing: 0) {
                LiquidGlassSegmentedBar(
                    titles: ["目录", "页面", "书签"],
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
                            Section("本文章节（\(viewModel.chapters.count)）") {
                                ForEach(Array(viewModel.chapters.enumerated()), id: \.element.id) { idx, chapter in
                                    Button {
                                        showTOCSheet = false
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
                                ?? "所属系列"
                            Section("系列全话 · \(seriesHeader)") {
                                if viewModel.isLoadingSeriesTOC && viewModel.seriesEpisodes.isEmpty {
                                    HStack(spacing: 10) {
                                        ProgressView().controlSize(.small)
                                        Text("正在加载系列目录…")
                                            .font(.system(size: 14))
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 6)
                                } else if viewModel.seriesEpisodes.isEmpty {
                                    Text("暂无更多系列话数")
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
                                                    Text("\(ep.textLength) 字")
                                                        .font(.system(size: 11.5))
                                                        .foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                if isCurrent {
                                                    Text("当前")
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
                            Section("全篇页面大纲（共 \(viewModel.totalPages) 页）") {
                                ForEach(viewModel.renderedPages) { page in
                                    tocPageRow(page: page)
                                }
                            }
                        }
                    } else if tocSelectedTab == 1 {
                        Section("全篇共 \(viewModel.totalPages) 页") {
                            ForEach(viewModel.renderedPages) { page in
                                tocPageRow(page: page)
                            }
                        }
                    } else {
                        Section("Pixiv 云端书签") {
                            let curPixivPage = viewModel.currentOneBasedPage()
                            if let marked = viewModel.cloudMarkedPage {
                                HStack(spacing: 12) {
                                    Image(systemName: "bookmark.fill")
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("已同步至第 \(marked) 页（原文分页）")
                                            .font(.system(size: 15, weight: .semibold))
                                        Text("Pixiv 官方云端书签，跨设备同步")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 4)

                                Button {
                                    showTOCSheet = false
                                    viewModel.jumpToPixivPageNumber(marked)
                                } label: {
                                    Label("跳转到书签位置", systemImage: "arrow.uturn.backward")
                                }

                                if marked != curPixivPage {
                                    Button {
                                        Task { await viewModel.syncCloudMarker(page: curPixivPage) }
                                    } label: {
                                        Label("更新云端书签到当前第 \(curPixivPage) 页", systemImage: "arrow.triangle.2.circlepath")
                                    }
                                }

                                Button(role: .destructive) {
                                    Task { await viewModel.removeCloudMarker() }
                                } label: {
                                    Label("移除云端书签", systemImage: "bookmark.slash")
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("暂无云端书签")
                                        .font(.system(size: 15, weight: .medium))
                                    Text("点击下方按钮可将当前阅读页同步到 Pixiv 账号云端书签。")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 4)

                                Button {
                                    Task { await viewModel.syncCloudMarker(page: curPixivPage) }
                                } label: {
                                    Label("同步当前第 \(curPixivPage) 页到云端书签", systemImage: "bookmark.fill")
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { showTOCSheet = false }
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
            return page.blocks.contains(where: { $0.id == viewModel.lastVisibleBlockID })
        }()
        let snippet = viewModel.pageSnippet(for: page)
        return Button {
            showTOCSheet = false
            if viewModel.isPagedMode {
                viewModel.jumpToRenderedPageIndex(page.id)
            } else if let firstBlock = page.blocks.first {
                viewModel.lastVisibleBlockID = firstBlock.id
                viewModel.targetScrollBlockID = firstBlock.id
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("第 \(page.id + 1) 页")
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
}

/// Lightweight prose block view that renders plain text & translated prose with native SwiftUI
/// `Text` (120 FPS in `LazyVStack`, zero UIViewRepresentable sizing overhead) and falls back to
/// cached `NovelTextKit2View` only when original inline ruby or clickable links are present.
private struct NovelProseBlockRow: View, Equatable {
    let blockID: Int
    let segments: [NovelParsedSegment]
    let plainText: String
    let translatedOverride: String?
    let isBilingualMode: Bool
    let fontSize: Double
    let lineSpacing: Double
    let fontFamily: String
    let isBoldText: Bool
    let firstLineIndent: Bool
    let fontRevision: Int
    let theme: NovelReaderTheme
    let onTapLink: (URL) -> Void

    static func == (lhs: NovelProseBlockRow, rhs: NovelProseBlockRow) -> Bool {
        lhs.blockID == rhs.blockID
            && lhs.plainText == rhs.plainText
            && lhs.translatedOverride == rhs.translatedOverride
            && lhs.isBilingualMode == rhs.isBilingualMode
            && lhs.fontSize == rhs.fontSize
            && lhs.lineSpacing == rhs.lineSpacing
            && lhs.fontFamily == rhs.fontFamily
            && lhs.isBoldText == rhs.isBoldText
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

    var body: some View {
        let extraLineSpacing = CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15))
        let font = NovelTypography.swiftUIFont(size: fontSize, family: fontFamily, bold: isBoldText)
        if let translated = translatedOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !translated.isEmpty {
            let pairs = isBilingualMode ? Self.bilingualPairs(translated: translated, original: plainText) : []
            if isBilingualMode && !pairs.isEmpty {
                let origFontSize = max(12.0, fontSize - 2.0)
                let origFont = NovelTypography.swiftUIFont(size: origFontSize, family: fontFamily, bold: false)
                let origLineSpacing = CGFloat(origFontSize) * CGFloat(max(0.12, lineSpacing - 1.2))
                // 用户决策：双语对照采用逐段交错排版（每段译文紧跟对应原文），避免长块译文把原文顶出屏幕。
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(NovelTypography.formatProse(pair.translated, firstLineIndent: firstLineIndent))
                                .font(font)
                                .foregroundStyle(theme.primaryTextColor)
                                .lineSpacing(extraLineSpacing)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)

                            if pair.translated != pair.original {
                                Text(NovelTypography.formatProse(pair.original, firstLineIndent: false))
                                    .font(origFont)
                                    .foregroundStyle(theme.secondaryTextColor)
                                    .lineSpacing(origLineSpacing)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .padding(.leading, 10)
                                    .overlay(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                                            .fill(theme.secondaryTextColor.opacity(0.28))
                                            .frame(width: 2)
                                            .padding(.vertical, 2)
                                    }
                            }
                        }
                    }
                }
            } else {
                Text(NovelTypography.formatProse(translated, firstLineIndent: firstLineIndent))
                    .font(font)
                    .foregroundStyle(theme.primaryTextColor)
                    .lineSpacing(extraLineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        } else if !hasRichInlineSegments {
            Text(NovelTypography.formatProse(plainText, firstLineIndent: firstLineIndent))
                .font(font)
                .foregroundStyle(theme.primaryTextColor)
                .lineSpacing(extraLineSpacing)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        } else {
            let key = "\(blockID)|\(Int(fontSize * 10))|\(Int(lineSpacing * 100))|\(fontFamily)|\(isBoldText ? 1 : 0)|\(firstLineIndent ? 1 : 0)|\(fontRevision)|\(theme.rawValue)"
            let attr = NovelTypography.buildAttributedProse(
                segments: segments,
                fontSize: fontSize,
                lineSpacing: lineSpacing,
                fontFamily: fontFamily,
                bold: isBoldText,
                firstLineIndent: firstLineIndent,
                textColor: theme.primaryUITextColor,
                secondaryColor: theme.secondaryUITextColor,
                translatedOverride: nil
            )
            NovelTextKit2View(contentKey: key, attributedText: attr, onTapLink: onTapLink)
        }
    }
}

/// Compact wrapping flow layout for novel detail tags so chips wrap naturally across rows
/// instead of forcing awkward horizontal scrolling.
private struct NovelTagFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 7
    var verticalSpacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if currentX > 0 && currentX + size.width > maxWidth {
                currentY += rowHeight + verticalSpacing
                currentX = 0
                rowHeight = 0
            }
            currentX += size.width + horizontalSpacing
            maxRowWidth = max(maxRowWidth, currentX - horizontalSpacing)
            rowHeight = max(rowHeight, size.height)
        }
        let finalWidth = maxWidth.isFinite ? maxWidth : maxRowWidth
        return CGSize(width: finalWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentY += rowHeight + verticalSpacing
                currentX = bounds.minX
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
            currentX += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
