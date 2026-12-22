import AppKit
import PDFKit
import PixAPCore
import SwiftUI
import UniformTypeIdentifiers

/// Pure native macOS 26 Desktop Artwork Workspace with OLED `#000000` canvas, zoomable viewer /
/// Ugoira player, floating Liquid Glass action bar, RTL-aware multi-page filmstrip, VLM image
/// translation overlay (`文A`), multi-page PDF export, and collapsible right Inspector (`⌥⌘I`).
// 用户决策：底栏保存按钮无长按且点击永远保存全部，分享按钮无长按仅单点分享，开启图片翻译后在爱心与分享之间展示无气泡「文A」按钮，三点菜单精简不含保存全部原图。
struct MacArtworkWorkspaceView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared

    let illustId: Int
    let initialTitle: String?
    let initialPageIndex: Int
    let isStandaloneWindow: Bool

    @State private var illust: PixivIllust?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var pageIndex: Int
    @State private var zoomCommand: MacZoomCommand?
    @State private var currentPageCGImage: CGImage?
    @State private var currentLoadedImagePage = -1

    @State private var translationBoxesByPage: [Int: [MacTranslatedBubbleBox]] = [:]
    @State private var showTranslationOverlay = false
    @State private var isTranslatingImage = false
    @State private var imageTranslationTask: Task<Void, Never>?

    @State private var isUpdatingBookmark = false
    @State private var isExportingPDF = false
    @State private var isChromeHidden = false
    @State private var isRestoreHover = false
    @State private var neighborPrefetchTask: Task<Void, Never>?
    @State private var mangaProgressOrigin: (scope: AuthSessionManager.ActiveAccountScopeSnapshot, clearEpoch: UInt64, deletionVersion: UInt64)?
    @State private var lastRecordedMangaPage = -1

    init(illustId: Int, initialTitle: String? = nil, initialPageIndex: Int = 0, isStandaloneWindow: Bool = false) {
        self.illustId = illustId
        self.initialTitle = initialTitle
        self.initialPageIndex = max(0, initialPageIndex)
        self.isStandaloneWindow = isStandaloneWindow
        _pageIndex = State(initialValue: max(0, initialPageIndex))
    }

    private var isMangaRTL: Bool { _ = appState.settingsRevision; return appState.runtime.settings.mangaZoomRTL }
    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var stageBackground: Color { colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor) }
    private var totalPages: Int { illust?.pageCountNormalized() ?? 1 }
    private var activeTranslationBoxes: [MacTranslatedBubbleBox] { translationBoxesByPage[pageIndex] ?? [] }

    private var isImageTranslationAvailable: Bool {
        _ = (translationSettings.isEnabled, translationSettings.translateImages, translationSettings.visionSupportStatus, translationSettings.hasAPIKey, translationSettings.isDemoMode)
        return TranslationService.shared.isImageTranslationEnabled
    }

    private var resolvedTitle: String {
        if let title = illust?.title, !title.isEmpty { return title }
        if let initialTitle, !initialTitle.isEmpty { return initialTitle }
        return "#\(illustId)"
    }

    var body: some View {
        HStack(spacing: 0) {
            mainStage.frame(maxWidth: .infinity, maxHeight: .infinity).background(stageBackground)
            if appState.inspectorVisible, let illust {
                MacArtworkInspectorView(
                    illust: illust,
                    onCopyOriginal: copyCurrentOriginalImage,
                    onFollowChanged: { self.illust?.user.isFollowed = $0 }
                )
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.spring(duration: 0.28, bounce: 0.05), value: appState.inspectorVisible)
        .navigationTitle(resolvedTitle)
        .background(keyboardShortcutsBridge)
        .task(id: illustId) { await loadIllustDetail() }
        .onChange(of: pageIndex) { _, newPage in
            currentPageCGImage = nil; currentLoadedImagePage = -1
            imageTranslationTask?.cancel(); isTranslatingImage = false
            neighborPrefetchTask?.cancel()
            if let illust { recordMangaContinueReadingIfNeeded(for: illust, page: newPage) }
        }
        .onDisappear { imageTranslationTask?.cancel(); neighborPrefetchTask?.cancel() }
    }

    // MARK: - Main Stage

    @ViewBuilder
    private var mainStage: some View {
        ZStack {
            stageBackground.ignoresSafeArea()
            if let illust {
                artworkStageContent(for: illust)
            } else if isLoading {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    if let initialTitle, !initialTitle.isEmpty {
                        Text(initialTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } else if let errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 32, weight: .medium)).foregroundStyle(.secondary)
                    Text(errorMessage).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                    Button(appState.l10n("retry", fallback: "重试")) { Task { await loadIllustDetail() } }.buttonStyle(.glass)
                }
                .padding(24)
            }
        }
    }

    private func artworkStageContent(for illust: PixivIllust) -> some View {
        ZStack {
            if illust.isUgoira {
                MacUgoiraPlayerView(
                    illust: illust,
                    onContextAction: handleCanvasContextAction,
                    onSingleClick: toggleChromeVisibility
                )
            } else {
                MacZoomableImageCanvas(
                    displayURL: illust.detailURL(pageIndex: pageIndex, quality: 1),
                    originalURL: illust.originalImageURL(at: pageIndex),
                    zoomCommand: $zoomCommand,
                    translationBoxes: activeTranslationBoxes,
                    showTranslationOverlay: showTranslationOverlay,
                    onLoadedCGImage: { handleLoadedCGImage($0, for: pageIndex, illust: illust) },
                    onContextAction: handleCanvasContextAction,
                    onSingleClick: toggleChromeVisibility
                )
                .id("\(illust.id)-\(pageIndex)")
            }

            if !illust.isUgoira && totalPages > 1 {
                pageNavigationArrowsOverlay
                    .opacity(isChromeHidden ? 0 : 1)
                    .allowsHitTesting(!isChromeHidden)
            }

            VStack(spacing: 10) {
                Spacer(minLength: 0)
                if !illust.isUgoira && totalPages > 1 { filmstripView(for: illust) }
                floatingActionBar(for: illust)
            }
            .padding(.horizontal, 18).padding(.bottom, 16)
            .opacity(isChromeHidden ? 0 : 1)
            .allowsHitTesting(!isChromeHidden)

            if isChromeHidden {
                VStack {
                    Spacer(minLength: 0)
                    Button(action: toggleChromeVisibility) {
                        Label(appState.l10n("show_controls", fallback: "显示控制栏"), systemImage: "eye")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .opacity(isRestoreHover ? 0.92 : 0.01)
                    .padding(.bottom, 14)
                    .onHover { hovering in
                        withAnimation(.easeInOut(duration: 0.16)) { isRestoreHover = hovering }
                    }
                }
            }
        }
    }

    private func toggleChromeVisibility() {
        withAnimation(.easeInOut(duration: 0.22)) {
            isChromeHidden.toggle()
            if !isChromeHidden { isRestoreHover = false }
        }
    }

    // MARK: - Page Navigation Arrows & Multi-page Filmstrip (RTL-aware)

    private var canStepLeft: Bool { isMangaRTL ? pageIndex < totalPages - 1 : pageIndex > 0 }
    private var canStepRight: Bool { isMangaRTL ? pageIndex > 0 : pageIndex < totalPages - 1 }

    private func stepLeft() {
        guard totalPages > 1 else { return }
        if isMangaRTL { if pageIndex < totalPages - 1 { pageIndex += 1 } } else if pageIndex > 0 { pageIndex -= 1 }
    }

    private func stepRight() {
        guard totalPages > 1 else { return }
        if isMangaRTL { if pageIndex > 0 { pageIndex -= 1 } } else if pageIndex < totalPages - 1 { pageIndex += 1 }
    }

    private var pageNavigationArrowsOverlay: some View {
        HStack {
            if canStepLeft { pageArrowButton("chevron.left", action: stepLeft).padding(.leading, 14) }
            Spacer()
            if canStepRight { pageArrowButton("chevron.right", action: stepRight).padding(.trailing, 14) }
        }
    }

    private func pageArrowButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).frame(width: 36, height: 36).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
    }

    private func filmstripView(for illust: PixivIllust) -> some View {
        let count = illust.pageCountNormalized()
        let orderedIndices = isMangaRTL ? Array((0..<count).reversed()) : Array(0..<count)

        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(orderedIndices, id: \.self) { idx in
                        let selected = idx == pageIndex
                        Button { pageIndex = idx } label: {
                            ZStack(alignment: .bottomTrailing) {
                                MacAsyncImageView(urlString: illust.detailURL(pageIndex: idx, quality: 0), maxPixelSize: 160, contentMode: .fill)
                                    .frame(width: 44, height: 56).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                Text("\(idx + 1)")
                                    .font(.system(size: 9, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(Color.black.opacity(0.62), in: Capsule()).padding(3)
                            }
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 2))
                            .opacity(selected ? 1.0 : 0.72)
                        }
                        .buttonStyle(.plain).id(idx)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .frame(maxWidth: 520, maxHeight: 68)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onChange(of: pageIndex) { _, target in
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(target, anchor: .center) }
            }
        }
    }

    // MARK: - Floating Liquid Glass Action Bar

    private func floatingActionBar(for illust: PixivIllust) -> some View {
        HStack(spacing: 12) {
            Button { toggleBookmark(forcePrivate: nil) } label: {
                Image(systemName: illust.isBookmarked ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(illust.isBookmarked ? Color.pink : Color.primary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain).disabled(isUpdatingBookmark).help(appState.l10n("bookmark", fallback: "收藏"))
            .contextMenu {
                Button { toggleBookmark(forcePrivate: true) } label: {
                    Label(appState.l10n("private_bookmark", fallback: "私密收藏"), systemImage: "lock.heart")
                }
                if illust.isBookmarked {
                    Button(role: .destructive) { toggleBookmark(forcePrivate: nil) } label: {
                        Label(appState.l10n("unbookmark", fallback: "取消收藏"), systemImage: "heart.slash")
                    }
                }
            }

            // No-bubble `文A` translate button (between heart & share when image translation is enabled)
            if !illust.isUgoira && isImageTranslationAvailable {
                Button { handleImageTranslateTap(for: illust) } label: {
                    Group {
                        if isTranslatingImage {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("文A").font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(showTranslationOverlay && !activeTranslationBoxes.isEmpty ? Color.accentColor : Color.primary)
                        }
                    }
                    .frame(minWidth: 28, minHeight: 28)
                }
                .buttonStyle(.plain).help(appState.l10n("translate_image", fallback: "翻译图片"))
            }

            // Share (single-click only, NO long-press)
            MacArtworkShareButton(items: shareItems(for: illust), helpText: appState.l10n("share", fallback: "分享"))
                .frame(width: 28, height: 28)

            // Save All Pages (single-click ALWAYS saves all pages, NO long-press)
            Button { appState.enqueueDownload(for: illust) } label: {
                Image(systemName: "arrow.down.circle").font(.system(size: 16, weight: .semibold)).frame(width: 28, height: 28)
            }
            .buttonStyle(.plain).help(appState.l10n("save_all_pages", fallback: "保存全部原图"))

            if !illust.isUgoira {
                Divider().frame(height: 16).opacity(0.35)
                HStack(spacing: 4) {
                    Button { zoomCommand = .zoomOut } label: {
                        Image(systemName: "minus.magnifyingglass").font(.system(size: 14, weight: .medium)).frame(width: 26, height: 26)
                    }.buttonStyle(.plain).help(appState.l10n("zoom_out", fallback: "缩小 (⌘-)"))
                    Button { zoomCommand = .reset } label: {
                        Text("100%").font(.caption.weight(.semibold).monospacedDigit()).padding(.horizontal, 6).frame(height: 26)
                    }.buttonStyle(.plain).help(appState.l10n("zoom_reset", fallback: "重置缩放 (⌘0)"))
                    Button { zoomCommand = .zoomIn } label: {
                        Image(systemName: "plus.magnifyingglass").font(.system(size: 14, weight: .medium)).frame(width: 26, height: 26)
                    }.buttonStyle(.plain).help(appState.l10n("zoom_in", fallback: "放大 (⌘+)"))
                }
            }

            Divider().frame(height: 16).opacity(0.35)

            if !isStandaloneWindow {
                Button {
                    appState.pendingArtworkRequest = MacArtworkWindowRequest(illustId: illust.id, title: illust.title, initialPageIndex: pageIndex)
                } label: {
                    Image(systemName: "arrow.up.forward.square").font(.system(size: 15, weight: .medium)).frame(width: 28, height: 28)
                }.buttonStyle(.plain).help(appState.l10n("mac_open_in_new_window", fallback: "在新窗口中打开"))
            }

            Button { appState.inspectorVisible.toggle() } label: {
                Image(systemName: "sidebar.trailing").font(.system(size: 15, weight: .medium))
                    .foregroundStyle(appState.inspectorVisible ? Color.accentColor : Color.primary).frame(width: 28, height: 28)
            }.buttonStyle(.plain).help(appState.l10n("mac_menu_toggle_inspector", fallback: "切换检查器") + " (⌥⌘I)")

            threeDotMenu(for: illust)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.14), radius: 12, y: 4)
    }

    // Three-dot Menu (NO "Save All Pages" duplicate!)
    private func threeDotMenu(for illust: PixivIllust) -> some View {
        Menu {
            if !illust.isUgoira && totalPages > 1 {
                Button { exportMultiPagePDF(for: illust) } label: {
                    Label(
                        isExportingPDF ? appState.l10n("exporting_pdf", fallback: "正在导出 PDF…") : appState.l10n("export_pdf", fallback: "导出多图 PDF"),
                        systemImage: "doc.richtext"
                    )
                }.disabled(isExportingPDF)
            }
            Button(action: copyCurrentOriginalImage) {
                Label(appState.l10n("copy_original_image", fallback: "复制原图"), systemImage: "photo.on.rectangle")
            }
            Button { copyArtworkInfo(for: illust) } label: {
                Label(appState.l10n("copy_artwork_info", fallback: "复制作品信息"), systemImage: "doc.plaintext")
            }
            Divider()
            Button(role: .destructive) { appState.muteIllust(illust) } label: {
                Label(appState.l10n("mute_artwork", fallback: "屏蔽该作品"), systemImage: "eye.slash")
            }
            Button(role: .destructive) { appState.muteUser(userId: illust.user.id, name: illust.user.name) } label: {
                Label(appState.l10n("mute_artist", fallback: "屏蔽该画师"), systemImage: "hand.raised")
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).frame(width: 28, height: 28)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private var keyboardShortcutsBridge: some View {
        Group {
            Button("") { stepLeft() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { stepRight() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { zoomCommand = .zoomIn }.keyboardShortcut("+", modifiers: .command)
            Button("") { zoomCommand = .zoomIn }.keyboardShortcut("=", modifiers: .command)
            Button("") { zoomCommand = .zoomOut }.keyboardShortcut("-", modifiers: .command)
            Button("") { zoomCommand = .reset }.keyboardShortcut("0", modifiers: .command)
        }
        .labelsHidden().frame(width: 0, height: 0).opacity(0.001).allowsHitTesting(false)
    }

    // MARK: - Detail Loading, History, Stats, Continue Reading & Tag Indexing

    private func loadIllustDetail() async {
        imageTranslationTask?.cancel(); neighborPrefetchTask?.cancel()
        translationBoxesByPage = [:]; showTranslationOverlay = false; isTranslatingImage = false
        currentPageCGImage = nil; currentLoadedImagePage = -1
        isLoading = illust == nil || illust?.id != illustId
        errorMessage = nil

        let runtime = appState.runtime
        do {
            let detail = try await runtime.api.getIllustDetail(id: illustId)
            guard !Task.isCancelled else { return }

            let liveScope = runtime.auth.activeScopeSnapshot
            mangaProgressOrigin = (
                liveScope,
                runtime.mangaContinueReadingStore.currentClearEpoch(for: liveScope),
                runtime.mangaContinueReadingStore.currentDeletionVersion(illustId: detail.id, for: liveScope)
            )
            lastRecordedMangaPage = -1
            illust = detail
            let clamped = min(max(initialPageIndex, 0), max(0, detail.pageCountNormalized() - 1))
            pageIndex = clamped
            isLoading = false

            runtime.recordHistory(illust: detail)
            runtime.recordStatsArtworkView(illust: detail)
            recordMangaContinueReadingIfNeeded(for: detail, page: clamped)
            if detail.isBookmarked, let accountKey = liveScope.persistenceAccountKey {
                let inputs = detail.tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) }
                try? runtime.bookmarkTagIndexStore.indexWorkTags(accountKey: accountKey, mediaType: .illustManga, workId: detail.id, tags: inputs)
            }
        } catch {
            guard !Task.isCancelled else { return }
            isLoading = false; errorMessage = error.localizedDescription
        }
    }

    private func recordMangaContinueReadingIfNeeded(for detail: PixivIllust, page: Int) {
        let runtime = appState.runtime
        let total = detail.pageCountNormalized()
        let seriesId = detail.series.flatMap { $0.id > 0 ? $0.id : nil }
        guard seriesId != nil || total >= MangaContinueReadingStore.minimumStandalonePageCount else { return }

        let liveScope = runtime.auth.activeScopeSnapshot
        let clampedPage = min(max(page, 0), max(0, total - 1))
        let canonicalCoverURL = [detail.imageUrls.large, detail.imageUrls.medium, detail.imageUrls.squareMedium, detail.detailURL(pageIndex: 0, quality: 1)]
            .first { !$0.isEmpty && !$0.hasPrefix("/") }

        if lastRecordedMangaPage == clampedPage {
            if let canonicalCoverURL {
                runtime.mangaContinueReadingStore.updateCoverURL(canonicalCoverURL, forIllustId: detail.id, liveScope: liveScope)
            }
            return
        }
        lastRecordedMangaPage = clampedPage

        let entry = MangaContinueReadingStore.Entry(
            illustId: detail.id, seriesId: seriesId, seriesTitle: detail.series?.title, title: detail.title,
            authorId: detail.user.id, authorName: detail.user.name, coverURL: canonicalCoverURL,
            pageIndex: clampedPage, pageCount: total, isNsfw: detail.isNsfw, isR18G: detail.isR18G,
            isSpoiler: detail.isSpoiler, isAI: detail.isAI, tags: detail.tags.map(\.name), hasContentMetadata: true
        )
        runtime.mangaContinueReadingStore.record(
            entry, liveScope: liveScope, expectedScope: mangaProgressOrigin?.scope,
            expectedClearEpoch: mangaProgressOrigin?.clearEpoch, expectedDeletionVersion: mangaProgressOrigin?.deletionVersion
        )
    }

    // MARK: - Image Load, Neighbor Prefetch & VLM Image Translation

    private func handleLoadedCGImage(_ cgImage: CGImage, for loadedPage: Int, illust: PixivIllust) {
        guard loadedPage == pageIndex else { return }
        currentPageCGImage = cgImage
        currentLoadedImagePage = loadedPage
        scheduleNeighborPrefetch(around: loadedPage, for: illust)
    }

    private func scheduleNeighborPrefetch(around activePage: Int, for illust: PixivIllust) {
        neighborPrefetchTask?.cancel()
        let count = illust.pageCountNormalized()
        guard count > 1 else { return }
        var urls: [String] = []
        if activePage + 1 < count { urls.append(illust.detailURL(pageIndex: activePage + 1, quality: 1)) }
        if activePage - 1 >= 0 { urls.append(illust.detailURL(pageIndex: activePage - 1, quality: 1)) }
        guard !urls.isEmpty else { return }

        let pipeline = appState.runtime.imagePipeline
        neighborPrefetchTask = Task.detached(priority: .utility) {
            for url in urls {
                guard !Task.isCancelled else { return }
                _ = try? await pipeline.fetchImageData(for: url)
            }
        }
    }

    private func handleImageTranslateTap(for illust: PixivIllust) {
        guard !isTranslatingImage else { return }
        if !(translationBoxesByPage[pageIndex] ?? []).isEmpty {
            showTranslationOverlay.toggle()
            return
        }

        let targetPage = pageIndex
        let context = TranslationContext(artworkTitle: illust.title, knownTags: illust.tags.map(\.name), isR18: illust.isNsfw)
        isTranslatingImage = true
        imageTranslationTask?.cancel()
        imageTranslationTask = Task { @MainActor in
            defer { isTranslatingImage = false }
            do {
                let sourceCGImage: CGImage
                if currentLoadedImagePage == targetPage, let loaded = currentPageCGImage {
                    sourceCGImage = loaded
                } else {
                    let data = try await appState.runtime.imagePipeline.fetchImageData(for: illust.detailURL(pageIndex: targetPage, quality: 1))
                    guard !Task.isCancelled, let decoded = MacImageLoaderCache.downsampleToCGImage(data: data, maxPixelSize: 2560) else { return }
                    sourceCGImage = decoded
                }
                let result = try await TranslationService.shared.translateImage(sourceCGImage, context: context)
                guard !Task.isCancelled, targetPage == pageIndex else { return }

                let boxes = result.blocks.map { block in
                    MacTranslatedBubbleBox(
                        id: "\(targetPage)-\(block.id)",
                        normalizedRect: block.normalizedRect,
                        translatedText: ComicColorMarkupParser.parse(block.translatedText).plainText,
                        originalText: block.originalText.isEmpty ? nil : block.originalText
                    )
                }
                translationBoxesByPage[targetPage] = boxes
                showTranslationOverlay = !boxes.isEmpty
                if boxes.isEmpty {
                    appState.showToast(appState.l10n("image_translation_no_text", fallback: "未检测到可翻译文字"))
                }
            } catch {
                guard !Task.isCancelled else { return }
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - Actions (Bookmark, Context Menu, Copy, PDF Export)

    private func toggleBookmark(forcePrivate: Bool?) {
        guard let current = illust, !isUpdatingBookmark else { return }
        isUpdatingBookmark = true
        Task { @MainActor in
            defer { isUpdatingBookmark = false }
            illust?.isBookmarked = await appState.toggleIllustBookmark(current, forcePrivate: forcePrivate)
        }
    }

    private func handleCanvasContextAction(_ action: MacCanvasContextAction) {
        guard let illust else { return }
        switch action {
        case .saveCurrentOriginal:
            let targetPage = pageIndex
            Task { @MainActor in
                do {
                    _ = try await appState.runtime.saveArtwork(illustId: illust.id, pageIndex: targetPage)
                    appState.showToast(appState.l10n("queued_download", fallback: "已加入下载队列"))
                } catch { appState.showToast(error.localizedDescription, isError: true) }
            }
        case .copyCurrentOriginal:
            copyCurrentOriginalImage()
        case .reverseImageSearch:
            if let url = URL(string: illust.detailURL(pageIndex: pageIndex, quality: 1)) {
                appState.pendingReverseSearchImageURL = url
                appState.selectedSection = .reverseSearch
            }
        }
    }

    private func copyCurrentOriginalImage() {
        guard let illust else { return }
        let urlString = illust.originalImageURL(at: pageIndex) ?? illust.detailURL(pageIndex: pageIndex, quality: 2)
        let pipeline = appState.runtime.imagePipeline
        Task { @MainActor in
            do {
                let data = try await pipeline.fetchImageData(for: urlString)
                guard let nsImage = NSImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
                NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([nsImage])
                appState.showToast(appState.l10n("copied_image", fallback: "已复制原图"))
            } catch { appState.showToast(error.localizedDescription, isError: true) }
        }
    }

    private func copyArtworkInfo(for illust: PixivIllust) {
        let tagsLine = illust.tags.map { "#\($0.name)" }.joined(separator: " ")
        let text = [illust.title, "\(illust.user.name) (ID: \(illust.user.id))", "Illust ID: \(illust.id)", tagsLine.isEmpty ? nil : tagsLine, "https://www.pixiv.net/artworks/\(illust.id)"]
            .compactMap { $0 }.joined(separator: "\n")
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        appState.showToast(appState.l10n("copied", fallback: "已复制作品信息"))
    }

    private func exportMultiPagePDF(for illust: PixivIllust) {
        let count = illust.pageCountNormalized()
        guard count > 1, !isExportingPDF else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]; panel.canCreateDirectories = true
        let safeTitle = illust.title.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = (safeTitle.isEmpty ? "PixAP_\(illust.id)" : "\(safeTitle)_\(illust.id)") + ".pdf"
        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }

        isExportingPDF = true
        let pipeline = appState.runtime.imagePipeline
        let urls = (0..<count).map { illust.originalImageURL(at: $0) ?? illust.detailURL(pageIndex: $0, quality: 2) }
        Task { @MainActor in
            defer { isExportingPDF = false }
            do {
                let pdf = PDFDocument()
                var pageNumber = 0
                for urlString in urls {
                    guard !Task.isCancelled else { return }
                    let data = try await pipeline.fetchImageData(for: urlString)
                    if let image = NSImage(data: data), let page = PDFPage(image: image) {
                        pdf.insert(page, at: pageNumber); pageNumber += 1
                    }
                }
                guard pageNumber > 0, pdf.write(to: destinationURL) else { throw CocoaError(.fileWriteUnknown) }
                appState.showToast(appState.l10n("pdf_exported", fallback: "PDF 导出成功"))
                MacFinderSaveManager.shared.revealFile(at: destinationURL)
            } catch { appState.showToast(error.localizedDescription, isError: true) }
        }
    }

    private func shareItems(for illust: PixivIllust) -> [Any] {
        var items: [Any] = []
        if let url = URL(string: "https://www.pixiv.net/artworks/\(illust.id)") { items.append(url) }
        if !illust.title.isEmpty { items.append(illust.title) }
        return items
    }
}

// MARK: - Native NSSharingServicePicker Single-Click Button

private struct MacArtworkShareButton: NSViewRepresentable {
    let items: [Any]
    let helpText: String

    final class Coordinator: NSObject {
        var items: [Any] = []
        @objc func handleClick(_ sender: NSButton) {
            guard !items.isEmpty else { return }
            NSSharingServicePicker(items: items).show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        button.isBordered = false; button.bezelStyle = .regularSquare
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        button.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: helpText)?.withSymbolConfiguration(config)
        button.contentTintColor = .labelColor
        button.target = context.coordinator; button.action = #selector(Coordinator.handleClick(_:))
        button.toolTip = helpText
        return button
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.items = items; nsView.toolTip = helpText
    }
}
