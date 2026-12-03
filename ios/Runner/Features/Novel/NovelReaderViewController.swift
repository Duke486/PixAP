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

// MARK: - Novel Reader ViewModel

@MainActor
final class NovelReaderViewModel: ObservableObject {
    let novelId: Int
    @Published var novel: PixivNovel?
    @Published var webData: PixivNovelWebResponse?
    @Published var allBlocks: [NovelRenderBlock] = []
    @Published var pagedBlocks: [[NovelRenderBlock]] = []
    @Published var chapters: [NovelChapterAnchor] = []

    @Published var isLoading = true
    @Published var errorMessage: String?

    // Reader Typography & Mode
    @Published var fontSize: Double
    @Published var lineSpacing: Double
    @Published var fontFamily: String
    @Published var readingMode: String // "scroll" | "paged"
    @Published var currentPageIndex: Int = 0

    // Reading Position Bookmark (`NovelViewerPersist.db`)
    @Published var positionBooked = false
    @Published var targetScrollBlockID: Int?
    var lastVisibleBlockID: Int = 0

    // AI Translation (reuses pure-Swift `TranslationService.shared`)
    @Published var showTranslation = false
    @Published var isTranslating = false
    @Published var translatedTitle: String?
    @Published var translatedCaption: String?
    @Published var translatedBlocks: [Int: String] = [:]
    private var translationHandles: [TranslationHandle] = []

    init(novelId: Int, preloadedNovel: PixivNovel?) {
        self.novelId = novelId
        self.novel = preloadedNovel
        let settings = PixAPRuntime.shared.settings
        self.fontSize = settings.novelFontSize
        self.lineSpacing = settings.novelLineSpacing
        self.fontFamily = settings.novelReaderFontFamily
        self.readingMode = settings.novelReadingMode
    }

    deinit {
        for h in translationHandles {
            h.cancel()
        }
    }

    var canShowAITranslate: Bool {
        TranslationService.shared.isFeatureAvailable
    }

    var displayedBlocks: [NovelRenderBlock] {
        if readingMode == "paged", pagedBlocks.indices.contains(currentPageIndex) {
            return pagedBlocks[currentPageIndex]
        }
        return allBlocks
    }

    var totalPages: Int {
        max(1, pagedBlocks.count)
    }

    func load() async {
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

            let segments = NovelMarkupParser.parseSegments(from: web)
            self.chapters = NovelMarkupParser.extractChapters(from: segments)
            self.allBlocks = Self.buildBlocks(from: segments, includePageDividers: true)
            let rawPages = NovelMarkupParser.splitPages(from: segments)
            self.pagedBlocks = rawPages.enumerated().map { pageIdx, segs in
                Self.buildBlocks(from: segs, includePageDividers: false, idOffset: pageIdx * 10_000)
            }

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

            // Restore saved reading position from `NovelViewerPersist.db`
            if let saved = try? PixAPRuntime.shared.novelViewerStore.offset(forNovelId: novelId) {
                self.positionBooked = true
                let savedVal = Int(saved.offset.rounded())
                if readingMode == "paged" {
                    self.currentPageIndex = min(max(0, savedVal), max(0, pagedBlocks.count - 1))
                } else if savedVal > 0 {
                    // Compatible with both block index & legacy pixel offsets
                    if allBlocks.contains(where: { $0.id == savedVal }) {
                        self.targetScrollBlockID = savedVal
                    } else if !allBlocks.isEmpty {
                        let approxIndex = min(allBlocks.count - 1, max(0, savedVal / 420))
                        self.targetScrollBlockID = allBlocks[approxIndex].id
                    }
                }
            }
            self.isLoading = false
        } catch {
            self.errorMessage = error.localizedDescription
            self.isLoading = false
        }
    }

    func persistTypography() {
        let s = PixAPRuntime.shared.settings
        s.novelFontSize = fontSize
        s.novelLineSpacing = lineSpacing
        s.novelReaderFontFamily = fontFamily
        s.novelReadingMode = readingMode
    }

    func adjustFontSize(delta: Double) {
        fontSize = min(max(fontSize + delta, 12.0), 32.0)
        persistTypography()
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
            NativeHUD.showSuccess(nextState ? (isPrivate ? "已悄悄收藏" : "已收藏小说") : "已取消收藏")
        } catch {
            current.isBookmarked = !nextState
            current.totalBookmarks += nextState ? -1 : 1
            novel = current
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func togglePositionBookmark() {
        if positionBooked {
            try? PixAPRuntime.shared.novelViewerStore.delete(novelId: novelId)
            positionBooked = false
            NativeHUD.showInfo("已清除阅读书签")
        } else {
            let value: Double = readingMode == "paged" ? Double(currentPageIndex) : Double(max(1, lastVisibleBlockID))
            try? PixAPRuntime.shared.novelViewerStore.saveOffset(value, forNovelId: novelId)
            positionBooked = true
            NativeHUD.showSuccess("已记录当前阅读位置")
        }
    }

    func autoSaveBookedPositionIfNeeded() {
        guard positionBooked else { return }
        let value: Double = readingMode == "paged" ? Double(currentPageIndex) : Double(max(1, lastVisibleBlockID))
        try? PixAPRuntime.shared.novelViewerStore.saveOffset(value, forNovelId: novelId)
    }

    func jumpToChapter(_ anchor: NovelChapterAnchor) {
        if readingMode == "paged" {
            currentPageIndex = min(max(0, anchor.pageIndex), max(0, pagedBlocks.count - 1))
        } else {
            if let match = allBlocks.first(where: {
                if case let .chapter(_, title, pIdx) = $0 {
                    return title == anchor.title && pIdx == anchor.pageIndex
                }
                return false
            }) {
                targetScrollBlockID = match.id
            }
        }
    }

    func jumpToPageNumber(_ oneBasedPage: Int) {
        let idx = min(max(0, oneBasedPage - 1), max(0, pagedBlocks.count - 1))
        if readingMode == "paged" {
            currentPageIndex = idx
        } else if let match = allBlocks.first(where: {
            if case let .pageBreak(_, pageNum) = $0 { return pageNum == oneBasedPage }
            return false
        }) {
            targetScrollBlockID = match.id
        }
    }

    func toggleAITranslation() {
        guard TranslationService.shared.isFeatureAvailable else { return }
        if !TranslationService.shared.canTranslate {
            NativeHUD.showInfo("请先在「更多 → AI 翻译」中启用并配置模型")
            return
        }
        if showTranslation {
            showTranslation = false
            return
        }
        showTranslation = true
        if !translatedBlocks.isEmpty || translatedTitle != nil {
            return
        }
        startTranslatingCurrentContent()
    }

    private func startTranslatingCurrentContent() {
        cancelTranslations()
        isTranslating = true
        let ctx = TranslationContext(
            artworkTitle: novel?.title,
            knownTags: novel?.tags.map(\.name) ?? [],
            isR18: novel?.isR18 ?? false
        )

        var pending = 0
        func finishOne() {
            pending = max(0, pending - 1)
            if pending == 0 {
                isTranslating = false
            }
        }

        if let title = novel?.title, !title.isEmpty {
            pending += 1
            let h = TranslationService.shared.translate(text: title, priority: .critical, context: ctx) { [weak self] res in
                if case let .translated(out, _) = res {
                    self?.translatedTitle = out
                }
                finishOne()
            }
            translationHandles.append(h)
        }

        if let caption = novel?.caption, !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let plainCaption = caption.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            pending += 1
            let h = TranslationService.shared.translateLongText(text: plainCaption, context: ctx) { [weak self] text, _, isFinal in
                self?.translatedCaption = text
                if isFinal { finishOne() }
            }
            translationHandles.append(h)
        }

        let proseBlocks = displayedBlocks.compactMap { block -> (Int, String)? in
            if case let .prose(id, _, plain) = block, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (id, plain)
            }
            return nil
        }

        for (blockID, plain) in proseBlocks {
            pending += 1
            let h = TranslationService.shared.translateLongText(text: plain, context: ctx) { [weak self] text, _, isFinal in
                self?.translatedBlocks[blockID] = text
                if isFinal { finishOne() }
            }
            translationHandles.append(h)
        }

        if pending == 0 {
            isTranslating = false
        }
    }

    func cancelTranslations() {
        for h in translationHandles { h.cancel() }
        translationHandles.removeAll()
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
            let plain = inlineBuffer.map { seg -> String in
                switch seg {
                case let .text(s): return s
                case let .ruby(base, _): return base
                case let .link(title, _): return title
                case let .pageJump(n): return "[跳转至第 \(n) 页]"
                default: return ""
                }
            }.joined()
            if !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(.prose(id: nextID, segments: inlineBuffer, plainText: plain))
                nextID += 1
            }
            inlineBuffer.removeAll(keepingCapacity: true)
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
    private var hostingController: UIHostingController<NovelReaderRootView>?
    private var commentsTransition: PadBottomGlassSheetTransition?

    init(novelId: Int, preloadedNovel: PixivNovel? = nil) {
        self.viewModel = NovelReaderViewModel(novelId: novelId, preloadedNovel: preloadedNovel)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        let rootView = NovelReaderRootView(
            viewModel: viewModel,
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
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        viewModel.autoSaveBookedPositionIfNeeded()
    }

    // MARK: - Mac Catalyst & Hardware Keyboard Shortcuts

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: "关闭阅读器", action: #selector(handleClose), input: UIKeyCommand.inputEscape, modifierFlags: []),
            UIKeyCommand(title: "上一页 / 上一话", action: #selector(handlePreviousKey), input: UIKeyCommand.inputLeftArrow, modifierFlags: []),
            UIKeyCommand(title: "下一页 / 下一话", action: #selector(handleNextKey), input: UIKeyCommand.inputRightArrow, modifierFlags: []),
            UIKeyCommand(title: "收藏小说", action: #selector(handleBookmarkKey), input: "l", modifierFlags: .command),
            UIKeyCommand(title: "记录阅读位置", action: #selector(handleSavePositionKey), input: "s", modifierFlags: .command),
            UIKeyCommand(title: "增大字号", action: #selector(handleIncreaseFontKey), input: "+", modifierFlags: .command),
            UIKeyCommand(title: "减小字号", action: #selector(handleDecreaseFontKey), input: "-", modifierFlags: .command),
        ]
    }

    @objc private func handleClose() {
        viewModel.autoSaveBookedPositionIfNeeded()
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handlePreviousKey() {
        if viewModel.readingMode == "paged", viewModel.currentPageIndex > 0 {
            viewModel.currentPageIndex -= 1
        } else if let prev = viewModel.webData?.seriesNavigation?.prevNovel, prev.viewable {
            switchToNovel(prev.id)
        }
    }

    @objc private func handleNextKey() {
        if viewModel.readingMode == "paged", viewModel.currentPageIndex + 1 < viewModel.totalPages {
            viewModel.currentPageIndex += 1
        } else if let next = viewModel.webData?.seriesNavigation?.nextNovel, next.viewable {
            switchToNovel(next.id)
        }
    }

    @objc private func handleBookmarkKey() {
        Task { await viewModel.toggleBookmark(isPrivate: false) }
    }

    @objc private func handleSavePositionKey() {
        viewModel.togglePositionBookmark()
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
        nav.modalPresentationStyle = .overFullScreen
        present(nav, animated: true)
    }

    private func openSeries(_ seriesId: Int) {
        let vc = NovelSeriesViewController(seriesId: seriesId)
        navigationController?.pushViewController(vc, animated: true)
    }

    private func switchToNovel(_ nextId: Int) {
        viewModel.autoSaveBookedPositionIfNeeded()
        let vc = NovelReaderViewController(novelId: nextId, preloadedNovel: nil)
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
    @State private var pendingExternalURL: URL?

    var body: some View {
        ZStack(alignment: .top) {
            Color(uiColor: .systemGroupedBackground)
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
                        Task { await viewModel.load() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                readerScrollContent
            }

            topFloatingChrome
        }
        .task {
            await viewModel.load()
        }
        .sheet(isPresented: $showSettingsSheet) {
            readerTypographySheet
                .presentationDetents([.height(340), .medium])
                .presentationDragIndicator(.visible)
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
            Button(action: onClose) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)

            if let novel = viewModel.novel, (isWide || viewModel.readingMode == "paged") {
                let badgeText = viewModel.readingMode == "paged"
                    ? (isWide ? "第 \(viewModel.currentPageIndex + 1)/\(viewModel.totalPages) 页" : "\(viewModel.currentPageIndex + 1)/\(viewModel.totalPages)")
                    : "\(novel.textLength) 字"
                Text(badgeText)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .glassEffect(.regular, in: .capsule)
            }

            Spacer(minLength: 4)

            if viewModel.canShowAITranslate && !viewModel.isLoading && viewModel.errorMessage == nil {
                Button {
                    viewModel.toggleAITranslation()
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isTranslating {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "translate")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        if isWide {
                            Text(viewModel.showTranslation ? "原文" : "AI 译")
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(viewModel.showTranslation ? Color.accentColor : .primary)
                    .padding(.horizontal, isWide ? 12 : 0)
                    .frame(minWidth: 40, minHeight: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
            }

            HStack(spacing: 2) {
                Button {
                    Task { await viewModel.toggleBookmark(isPrivate: false) }
                } label: {
                    Image(systemName: (viewModel.novel?.isBookmarked ?? false) ? "heart.fill" : "heart")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle((viewModel.novel?.isBookmarked ?? false) ? .pink : .primary)
                        .frame(width: 34, height: 36)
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

                Button {
                    viewModel.togglePositionBookmark()
                } label: {
                    Image(systemName: viewModel.positionBooked ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(viewModel.positionBooked ? Color.accentColor : .primary)
                        .frame(width: 34, height: 36)
                }
                .buttonStyle(.plain)

                if !viewModel.chapters.isEmpty || viewModel.totalPages > 1 {
                    Button {
                        showTOCSheet = true
                    } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 36)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showSettingsSheet = true
                } label: {
                    Image(systemName: "textformat.size")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 36)
                }
                .buttonStyle(.plain)

                Button(action: onShare) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 36)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)
            .frame(height: 40)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var readerScrollContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Color.clear.frame(height: 56)

                    if let novel = viewModel.novel,
                       viewModel.readingMode == "scroll" || viewModel.currentPageIndex == 0 {
                        novelHeaderCard(novel)
                    }

                    ForEach(viewModel.displayedBlocks) { block in
                        renderBlock(block)
                            .id(block.id)
                            .onAppear {
                                viewModel.lastVisibleBlockID = block.id
                            }
                    }

                    if viewModel.readingMode == "paged" && viewModel.totalPages > 1 {
                        pagedControlsBar
                    }

                    if let nav = viewModel.webData?.seriesNavigation,
                       (nav.prevNovel != nil || nav.nextNovel != nil) {
                        seriesNavigationCard(nav)
                    }

                    commentsFooterButton
                        .padding(.bottom, 36)
                }
                .padding(.horizontal, UIDevice.current.isPadOrMac ? 32 : 18)
                .frame(maxWidth: 740)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: viewModel.targetScrollBlockID) { _, target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(target, anchor: .top)
                }
                viewModel.targetScrollBlockID = nil
            }
            .onChange(of: viewModel.currentPageIndex) { _, _ in
                if let first = viewModel.displayedBlocks.first {
                    proxy.scrollTo(first.id, anchor: .top)
                }
            }
        }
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
                            Label(stitle, systemImage: "books.vertical")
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
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if novel.isAI {
                    Text("AI 生成")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary, in: Capsule())
                }
                ForEach(Array(novel.tags.enumerated()), id: \.offset) { _, tag in
                    novelTagChip(tag)
                }
            }
        }
    }

    private func novelTagChip(_ tag: PixivTag) -> some View {
        let label: String
        if let tr = tag.translatedName, !tr.isEmpty {
            label = "#\(tag.name) · \(tr)"
        } else {
            label = "#\(tag.name)"
        }
        return Button {
            onOpenTag(tag.name)
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.09), in: Capsule())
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
        case let .chapter(_, title, _):
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: min(26, viewModel.fontSize + 4), weight: .bold))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                Rectangle()
                    .fill(Color.accentColor.opacity(0.35))
                    .frame(width: 44, height: 2.5)
                    .clipShape(Capsule())
            }
            .padding(.top, 10)

        case let .pageBreak(_, pageNumber):
            HStack(spacing: 12) {
                Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.5)
                Text("第 \(pageNumber) 页")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
                Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.5)
            }
            .padding(.vertical, 8)

        case let .prose(id, segments, _):
            let overrideText = viewModel.showTranslation ? viewModel.translatedBlocks[id] : nil
            let attr = NovelTypography.buildAttributedProse(
                segments: segments,
                fontSize: viewModel.fontSize,
                lineSpacing: viewModel.lineSpacing,
                fontFamily: viewModel.fontFamily,
                translatedOverride: overrideText
            )
            NovelTextKit2View(attributedText: attr) { url in
                if url.scheme == "pixap-novel", url.host == "jump",
                   let pageNum = Int(url.lastPathComponent) {
                    viewModel.jumpToPageNumber(pageNum)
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
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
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
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            )
        }
    }

    private var pagedControlsBar: some View {
        HStack {
            Button {
                if viewModel.currentPageIndex > 0 {
                    viewModel.currentPageIndex -= 1
                }
            } label: {
                Label("上一页", systemImage: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.currentPageIndex <= 0)
            .opacity(viewModel.currentPageIndex <= 0 ? 0.4 : 1)
            .glassEffect(.regular.interactive(), in: .capsule)

            Spacer()

            Text("\(viewModel.currentPageIndex + 1) / \(viewModel.totalPages)")
                .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                if viewModel.currentPageIndex + 1 < viewModel.totalPages {
                    viewModel.currentPageIndex += 1
                }
            } label: {
                HStack(spacing: 4) {
                    Text("下一页")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.currentPageIndex + 1 >= viewModel.totalPages)
            .opacity(viewModel.currentPageIndex + 1 >= viewModel.totalPages ? 0.4 : 1)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .padding(.top, 12)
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
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    private var fontFamilyBinding: Binding<Int> {
        Binding<Int>(
            get: {
                switch viewModel.fontFamily {
                case "serif": return 1
                case "rounded": return 2
                default: return 0
                }
            },
            set: { idx in
                viewModel.fontFamily = idx == 1 ? "serif" : (idx == 2 ? "rounded" : "system")
                viewModel.persistTypography()
            }
        )
    }

    private var readingModeBinding: Binding<Int> {
        Binding<Int>(
            get: { viewModel.readingMode == "paged" ? 1 : 0 },
            set: { idx in
                viewModel.readingMode = idx == 1 ? "paged" : "scroll"
                viewModel.persistTypography()
            }
        )
    }

    private var readerTypographySheet: some View {
        NavigationStack {
            Form {
                Section("字号与行距") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("字体大小")
                            Spacer()
                            Text("\(Int(viewModel.fontSize)) pt")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $viewModel.fontSize, in: 12...32, step: 1) { _ in
                            viewModel.persistTypography()
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("行距倍数")
                            Spacer()
                            Text(String(format: "%.2f×", viewModel.lineSpacing))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Slider(value: $viewModel.lineSpacing, in: 1.2...2.2, step: 0.05) { _ in
                            viewModel.persistTypography()
                        }
                    }
                }
                Section("字体与阅读模式") {
                    HStack {
                        Text("正文字体")
                        Spacer()
                        LiquidGlassSegmentedBar(
                            titles: ["系统", "宋体", "圆体"],
                            selectedIndex: fontFamilyBinding,
                            height: 34
                        )
                        .frame(width: 190, height: 34)
                    }
                    HStack {
                        Text("排版方式")
                        Spacer()
                        LiquidGlassSegmentedBar(
                            titles: ["滚动阅读", "分页阅读"],
                            selectedIndex: readingModeBinding,
                            height: 34
                        )
                        .frame(width: 190, height: 34)
                    }
                }
            }
            .navigationTitle("阅读排版")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showSettingsSheet = false }
                }
            }
        }
    }

    private var tocSheet: some View {
        NavigationStack {
            List {
                if !viewModel.chapters.isEmpty {
                    Section("章节目录") {
                        ForEach(viewModel.chapters) { chapter in
                            Button {
                                showTOCSheet = false
                                viewModel.jumpToChapter(chapter)
                            } label: {
                                HStack {
                                    Text(chapter.title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text("第 \(chapter.pageIndex + 1) 页")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if viewModel.totalPages > 1 {
                    Section("页面跳转") {
                        ForEach(0..<viewModel.totalPages, id: \.self) { idx in
                            Button {
                                showTOCSheet = false
                                viewModel.jumpToPageNumber(idx + 1)
                            } label: {
                                HStack {
                                    Text("第 \(idx + 1) 页")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if viewModel.readingMode == "paged" && viewModel.currentPageIndex == idx {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { showTOCSheet = false }
                }
            }
        }
    }
}
