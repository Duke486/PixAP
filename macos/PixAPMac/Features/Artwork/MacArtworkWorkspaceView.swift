import AppKit
import PDFKit
import PixAPCore
import SwiftUI
import UniformTypeIdentifiers

/// Pure native macOS 26 Desktop Artwork Workspace with OLED `#000000` canvas, zoomable viewer /
/// Ugoira player, floating Liquid Glass action bar, RTL-aware multi-page filmstrip, VLM + CoreText
/// comic translation overlay (`文A`) with auto-translate & prefetch, multi-page PDF export, and
/// collapsible right Inspector (`⌥⌘I`) bridged to the top-right window toolbar.
// 用户决策：底栏保存按钮无长按且点击永远保存全部，开启图片翻译后展示无气泡「文A」按钮，分享与检查器切换位于窗口顶部工具栏，三点菜单精简不含保存全部原图。
struct MacArtworkWorkspaceView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared
    @StateObject private var translationSession = MacComicPageTranslationSession()

    let illustId: Int
    let initialTitle: String?
    let initialPageIndex: Int
    let isStandaloneWindow: Bool

    @State private var illust: PixivIllust?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var pageIndex: Int
    @State private var zoomCommand: MacZoomCommand?
    @State private var liveZoomScale: CGFloat = 1.0
    @State private var currentPageCGImage: CGImage?
    @State private var currentLoadedImagePage = -1
    @State private var isUpdatingBookmark = false
    @State private var isExportingPDF = false
    @State private var isChromeHidden = false
    @State private var isRestoreHover = false
    @State private var isLightboxOpen = false
    @State private var localInspectorVisible = true
    @StateObject private var lightboxPresenter = MacArtworkLightboxPresenter()
    @State private var neighborPrefetchTask: Task<Void, Never>?
    @State private var mangaProgressOrigin: (scope: AuthSessionManager.ActiveAccountScopeSnapshot, clearEpoch: UInt64, deletionVersion: UInt64)?
    @State private var lastRecordedMangaPage = -1
    @State private var keyMonitor: Any?

    init(illustId: Int, initialTitle: String? = nil, initialPageIndex: Int = 0, isStandaloneWindow: Bool = false) {
        self.illustId = illustId; self.initialTitle = initialTitle
        self.initialPageIndex = max(0, initialPageIndex); self.isStandaloneWindow = isStandaloneWindow
        _pageIndex = State(initialValue: max(0, initialPageIndex))
    }

    private var isMangaRTL: Bool { _ = appState.settingsRevision; return appState.runtime.settings.mangaZoomRTL }
    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var stageBackground: Color { colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor) }
    private var totalPages: Int { illust?.pageCountNormalized() ?? 1 }
    private var artworkShareURL: URL { URL(string: "https://www.pixiv.net/artworks/\(illustId)")! }
    private var isImageTranslationAvailable: Bool {
        _ = (translationSettings.isEnabled, translationSettings.translateImages, translationSettings.visionSupportStatus, translationSettings.hasAPIKey, translationSettings.isDemoMode)
        return TranslationService.shared.isImageTranslationEnabled
    }
    private var activeRenderedBlocks: [MacComicRenderedBlock] {
        _ = translationSession.cacheRevision
        return translationSession.renderedBlocks(for: pageIndex)
    }
    private var resolvedTitle: String {
        if let title = illust?.title, !title.isEmpty { return title }
        if let initialTitle, !initialTitle.isEmpty { return initialTitle }
        return "#\(illustId)"
    }
    private func resolvedDisplayQuality(for detail: PixivIllust) -> Int {
        _ = appState.settingsRevision
        let settings = appState.runtime.settings
        return (detail.type == "manga" || detail.pageCountNormalized() > 1) ? settings.mangaQuality : settings.pictureQuality
    }

    private var effectiveInspectorVisible: Bool {
        isStandaloneWindow ? localInspectorVisible : appState.inspectorVisible
    }

    private func toggleInspector() {
        if isStandaloneWindow {
            localInspectorVisible.toggle()
        } else {
            appState.inspectorVisible.toggle()
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            mainStage.frame(maxWidth: .infinity, maxHeight: .infinity).background(stageBackground)
            if effectiveInspectorVisible, let illust {
                MacArtworkInspectorView(illust: illust, onCopyOriginal: copyCurrentOriginalImage, onFollowChanged: { self.illust?.user.isFollowed = $0 })
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.spring(duration: 0.28, bounce: 0.05), value: effectiveInspectorVisible)
        .navigationTitle(resolvedTitle)
        .focusedSceneValue(\.macToggleInspector) { toggleInspector() }
        .toolbar { if isStandaloneWindow { standaloneToolbarContent } }
        .background(keyboardShortcutsBridge)
        .task(id: illustId) { await loadIllustDetail() }
        .onAppear {
            publishToolbarBridgeIfInline()
            installKeyboardMonitorIfNeeded()
        }
        .onChange(of: appState.appLockManager.isAppLocked) { _, locked in
            if locked && isLightboxOpen {
                lightboxPresenter.dismiss(animated: false)
                isLightboxOpen = false
            }
        }
        .onChange(of: pageIndex) { _, newPage in
            liveZoomScale = 1.0; currentPageCGImage = nil; currentLoadedImagePage = -1
            neighborPrefetchTask?.cancel()
            if let illust {
                recordMangaContinueReadingIfNeeded(for: illust, page: newPage)
                translationSession.cancelOutOfWindow(currentPage: newPage, totalPages: totalPages, keepCurrent: translationSession.isAutoSessionActive)
                if translationSession.isAutoSessionActive && isImageTranslationAvailable && translationSettings.autoTranslateImagesOnSwipe && !illust.isUgoira {
                    startComicTranslation(for: illust, page: newPage, userInitiated: false)
                } else {
                    translationSession.cancel(endAutoSession: false)
                }
            }
        }
        .onChange(of: translationSettings.autoTranslateImagesOnSwipe) { _, enabled in
            if !enabled {
                translationSession.cancel(endAutoSession: true)
            } else if translationSession.isAutoSessionActive, translationSession.showOverlay, !translationSession.isTranslating, let illust {
                translationSession.schedulePrefetch(illust: illust, from: pageIndex, quality: resolvedDisplayQuality(for: illust), pipeline: appState.runtime.imagePipeline)
            }
        }
        .onChange(of: translationSettings.currentLanguage) { _, newLang in
            translationSession.handleLanguageChanged(newLang)
        }
        .onDisappear {
            removeKeyboardMonitor()
            lightboxPresenter.dismiss(animated: false)
            isLightboxOpen = false
            translationSession.cancel(endAutoSession: true)
            neighborPrefetchTask?.cancel()
            clearToolbarBridgeIfInline()
        }
    }

    // MARK: - Toolbar Bridge

    private func publishToolbarBridgeIfInline() {
        guard !isStandaloneWindow else { return }
        appState.activeToolbarSharePayload = MacToolbarSharePayload(title: resolvedTitle, url: artworkShareURL)
        appState.activeToolbarSupportsInspector = true
    }
    private func clearToolbarBridgeIfInline() {
        guard !isStandaloneWindow, appState.activeToolbarSharePayload?.url == artworkShareURL else { return }
        appState.activeToolbarSharePayload = nil; appState.activeToolbarSupportsInspector = false
    }
    @ToolbarContentBuilder
    private var standaloneToolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            ShareLink(item: artworkShareURL, subject: Text(resolvedTitle)) { Image(systemName: "square.and.arrow.up") }.help(appState.l10n("share", fallback: "分享"))
            Button { toggleInspector() } label: {
                Image(systemName: "sidebar.trailing")
                    .foregroundStyle(effectiveInspectorVisible ? Color.accentColor : Color.primary)
            }
            .help(appState.l10n("mac_menu_toggle_inspector", fallback: "切换检查器") + " (⌥⌘I)")
        }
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
                    if let initialTitle, !initialTitle.isEmpty { Text(initialTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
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
        let displayQuality = resolvedDisplayQuality(for: illust)
        return ZStack {
            if illust.isUgoira {
                MacUgoiraPlayerView(illust: illust, onContextAction: handleCanvasContextAction, onSingleClick: toggleChromeVisibility)
            } else {
                MacZoomableImageCanvas(
                    displayURL: illust.detailURL(pageIndex: pageIndex, quality: displayQuality),
                    originalURL: illust.originalImageURL(at: pageIndex), zoomCommand: $zoomCommand,
                    renderedBlocks: activeRenderedBlocks, targetLanguage: translationSession.targetLanguage,
                    showTranslationOverlay: translationSession.showOverlay, isMangaRTL: isMangaRTL,
                    onLoadedCGImage: { handleLoadedCGImage($0, for: pageIndex, illust: illust) },
                    onContextAction: handleCanvasContextAction, onSingleClick: toggleChromeVisibility,
                    onScrollWheelPageTurn: totalPages > 1 ? { stepPage(by: $0) } : nil,
                    onZoomScaleChanged: { liveZoomScale = $0 }
                )
                .id("\(illust.id)-\(pageIndex)-\(displayQuality)")
            }

            if !illust.isUgoira && totalPages > 1 {
                HStack {
                    if canStepLeft { pageArrowButton("chevron.left", action: stepLeft).padding(.leading, 14) }
                    Spacer()
                    if canStepRight { pageArrowButton("chevron.right", action: stepRight).padding(.trailing, 14) }
                }
                .opacity(isChromeHidden ? 0 : 1).allowsHitTesting(!isChromeHidden)
            }

            VStack(spacing: 10) {
                Spacer(minLength: 0)
                if !illust.isUgoira && totalPages > 1 { filmstripView(for: illust) }
                floatingActionBar(for: illust)
            }
            .padding(.horizontal, 18).padding(.bottom, 16)
            .opacity(isChromeHidden ? 0 : 1).allowsHitTesting(!isChromeHidden)

            if isChromeHidden {
                VStack {
                    Spacer(minLength: 0)
                    Button(action: toggleChromeVisibility) {
                        Label(appState.l10n("show_controls", fallback: "显示控制栏"), systemImage: "eye").font(.caption2.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 5)
                    }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule)
                    .opacity(isRestoreHover ? 0.92 : 0.01).padding(.bottom, 14)
                    .onHover { hovering in withAnimation(.easeInOut(duration: 0.16)) { isRestoreHover = hovering } }
                }
            }
        }
    }

    private func toggleChromeVisibility() { withAnimation(.easeInOut(duration: 0.22)) { isChromeHidden.toggle(); if !isChromeHidden { isRestoreHover = false } } }
    /// Telegram-style instant borderless pure-black fullscreen lightbox over the active display
    /// (zero macOS Space transition delay; syncs page index seamlessly and dismisses on Esc/button).
    private func toggleArtworkLightbox() {
        if isLightboxOpen {
            lightboxPresenter.dismiss(animated: true)
            isLightboxOpen = false
            return
        }
        guard let illust else { return }
        let displayQuality = resolvedDisplayQuality(for: illust)
        isLightboxOpen = true
        let content = MacArtworkLightboxOverlayView(
            illust: illust,
            displayQuality: displayQuality,
            isMangaRTL: isMangaRTL,
            pageIndex: $pageIndex,
            translationSession: translationSession,
            onSaveAll: { appState.enqueueDownload(for: illust) },
            onContextAction: handleCanvasContextAction,
            onLoadedCGImage: { cg, page in handleLoadedCGImage(cg, for: page, illust: illust) },
            onDismiss: {
                lightboxPresenter.dismiss(animated: true)
                isLightboxOpen = false
            }
        )
        .environmentObject(appState)
        .preferredColorScheme(.dark)
        lightboxPresenter.present(content: content) {
            isLightboxOpen = false
        }
    }
    private var canStepLeft: Bool { isMangaRTL ? pageIndex < totalPages - 1 : pageIndex > 0 }
    private var canStepRight: Bool { isMangaRTL ? pageIndex > 0 : pageIndex < totalPages - 1 }
    private func stepLeft() { stepPage(by: isMangaRTL ? 1 : -1) }
    private func stepRight() { stepPage(by: isMangaRTL ? -1 : 1) }
    private func stepPage(by delta: Int) {
        guard totalPages > 1, delta != 0 else { return }
        let target = min(max(0, pageIndex + delta), totalPages - 1)
        if target != pageIndex { pageIndex = target }
    }
    private func pageArrowButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).frame(width: 36, height: 36).contentShape(Circle()) }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle)
    }

    private func filmstripView(for illust: PixivIllust) -> some View {
        let count = illust.pageCountNormalized()
        let orderedIndices = isMangaRTL ? Array((0..<count).reversed()) : Array(0..<count)
        return ScrollViewReader { proxy in
            MacHorizontalScrollView(stepWidth: 260, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(orderedIndices, id: \.self) { idx in
                        let selected = idx == pageIndex
                        Button { pageIndex = idx } label: {
                            ZStack(alignment: .bottomTrailing) {
                                MacAsyncImageView(urlString: illust.detailURL(pageIndex: idx, quality: 0), maxPixelSize: 160, contentMode: .fill)
                                    .frame(width: 44, height: 56).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                Text("\(idx + 1)").font(.system(size: 9, weight: .bold).monospacedDigit()).foregroundStyle(.white)
                                    .padding(.horizontal, 4).padding(.vertical, 1).background(Color.black.opacity(0.62), in: Capsule()).padding(3)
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
            .onChange(of: pageIndex) { _, target in withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(target, anchor: .center) } }
        }
    }

    // MARK: - Floating Liquid Glass Action Bar (Share & Inspector Toggle live in Top-Right Toolbar)

    private func floatingActionBar(for illust: PixivIllust) -> some View {
        HStack(spacing: 12) {
            Button { toggleBookmark(forcePrivate: nil) } label: {
                Image(systemName: illust.isBookmarked ? "heart.fill" : "heart").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(illust.isBookmarked ? Color.pink : Color.primary).frame(width: 28, height: 28)
            }
            .buttonStyle(.plain).disabled(isUpdatingBookmark).help(appState.l10n("bookmark", fallback: "收藏"))
            .contextMenu {
                Button { toggleBookmark(forcePrivate: true) } label: { Label(appState.l10n("private_bookmark", fallback: "私密收藏"), systemImage: "lock.heart") }
                if illust.isBookmarked {
                    Button(role: .destructive) { toggleBookmark(forcePrivate: nil) } label: { Label(appState.l10n("unbookmark", fallback: "取消收藏"), systemImage: "heart.slash") }
                }
            }

            if !illust.isUgoira && isImageTranslationAvailable {
                Button { handleImageTranslateTap(for: illust) } label: {
                    Group {
                        if translationSession.isTranslating { ProgressView().controlSize(.small) }
                        else {
                            Image(systemName: "translate")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(translationSession.showOverlay && (!activeRenderedBlocks.isEmpty || translationSession.isAutoSessionActive) ? Color.accentColor : Color.primary)
                        }
                    }.frame(minWidth: 28, minHeight: 28)
                }
                .buttonStyle(.plain).help(appState.l10n("translate_image", fallback: "翻译图片"))
            }

            // Save All Pages (single-click ALWAYS saves all pages, NO long-press)
            Button { appState.enqueueDownload(for: illust) } label: {
                Image(systemName: "arrow.down.circle").font(.system(size: 16, weight: .semibold)).frame(width: 28, height: 28)
            }
            .buttonStyle(.plain).help(appState.l10n("save_all_pages", fallback: "保存全部原图"))

            if !illust.isUgoira {
                Divider().frame(height: 16).opacity(0.35)
                HStack(spacing: 4) {
                    Button { zoomCommand = .zoomOut } label: { Image(systemName: "minus.magnifyingglass").font(.system(size: 14, weight: .medium)).frame(width: 26, height: 26) }
                        .buttonStyle(.plain).help(appState.l10n("zoom_out", fallback: "缩小 (⌘-)"))
                    Button { zoomCommand = .reset } label: {
                        Text("\(Int((liveZoomScale * 100).rounded()))%").font(.caption.weight(.semibold).monospacedDigit()).frame(minWidth: 42, minHeight: 26)
                    }
                    .buttonStyle(.plain).help(appState.l10n("zoom_reset", fallback: "重置缩放 (⌘0)"))
                    Button { zoomCommand = .zoomIn } label: { Image(systemName: "plus.magnifyingglass").font(.system(size: 14, weight: .medium)).frame(width: 26, height: 26) }
                        .buttonStyle(.plain).help(appState.l10n("zoom_in", fallback: "放大 (⌘+)"))
                }
            }

            Divider().frame(height: 16).opacity(0.35)

            if !isStandaloneWindow {
                Button {
                    appState.pendingArtworkRequest = MacArtworkWindowRequest(illustId: illust.id, title: illust.title, initialPageIndex: pageIndex)
                } label: { Image(systemName: "arrow.up.forward.square").font(.system(size: 15, weight: .medium)).frame(width: 28, height: 28) }
                    .buttonStyle(.plain).help(appState.l10n("mac_open_in_new_window", fallback: "在新窗口中打开"))
            }

            Button(action: toggleArtworkLightbox) {
                Image(systemName: isLightboxOpen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 14.5, weight: .medium))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help(
                isLightboxOpen
                    ? appState.l10n("exit_fullscreen", fallback: "退出全屏")
                    : appState.l10n("enter_fullscreen", fallback: "进入全屏")
            )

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
                    Label(isExportingPDF ? appState.l10n("exporting_pdf", fallback: "正在导出 PDF…") : appState.l10n("export_pdf", fallback: "导出多图 PDF"), systemImage: "doc.richtext")
                }.disabled(isExportingPDF)
            }
            Button(action: copyCurrentOriginalImage) { Label(appState.l10n("copy_original_image", fallback: "复制原图"), systemImage: "photo.on.rectangle") }
            Button { copyArtworkInfo(for: illust) } label: { Label(appState.l10n("copy_artwork_info", fallback: "复制作品信息"), systemImage: "doc.plaintext") }
            Divider()
            Button(role: .destructive) { appState.muteIllust(illust) } label: { Label(appState.l10n("mute_artwork", fallback: "屏蔽该作品"), systemImage: "eye.slash") }
            Button(role: .destructive) { appState.muteUser(userId: illust.user.id, name: illust.user.name) } label: { Label(appState.l10n("mute_artist", fallback: "屏蔽该画师"), systemImage: "hand.raised") }
        } label: { Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).frame(width: 28, height: 28) }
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

    private func installKeyboardMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !appState.appLockManager.isAppLocked, !isLightboxOpen else { return event }
            guard let keyWindow = NSApp.keyWindow,
                  keyWindow.attachedSheet == nil,
                  event.window === keyWindow else { return event }
            if let responder = keyWindow.firstResponder,
               responder is NSTextView || responder is NSTextField {
                return event
            }
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard modifiers.isEmpty else { return event }

            // Esc: reset zoom if zoomed > 1.0x, otherwise pop back in inline mode.
            if event.keyCode == 53 {
                if liveZoomScale > 1.01 {
                    zoomCommand = .reset
                    return nil
                }
                if !isStandaloneWindow {
                    dismiss()
                    return nil
                }
                return event
            }

            // Space or F: toggle fullscreen lightbox.
            let keyChar = event.charactersIgnoringModifiers?.lowercased()
            if event.keyCode == 49 || keyChar == "f" {
                guard illust != nil else { return event }
                toggleArtworkLightbox()
                return nil
            }

            // T: toggle current page image translation ("文A").
            if keyChar == "t" {
                if let illust, !illust.isUgoira, isImageTranslationAvailable {
                    handleImageTranslateTap(for: illust)
                    return nil
                }
            }
            return event
        }
    }

    private func removeKeyboardMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }

    // MARK: - Detail Loading, History, Stats, Continue Reading & Tag Indexing

    private func loadIllustDetail() async {
        translationSession.resetAll(); neighborPrefetchTask?.cancel()
        liveZoomScale = 1.0; currentPageCGImage = nil; currentLoadedImagePage = -1
        isLoading = illust == nil || illust?.id != illustId; errorMessage = nil
        publishToolbarBridgeIfInline()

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
            lastRecordedMangaPage = -1; illust = detail
            let clamped = min(max(initialPageIndex, 0), max(0, detail.pageCountNormalized() - 1))
            pageIndex = clamped; isLoading = false; publishToolbarBridgeIfInline()

            runtime.recordHistory(illust: detail); runtime.recordStatsArtworkView(illust: detail)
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
        let runtime = appState.runtime, total = detail.pageCountNormalized()
        let seriesId = detail.series.flatMap { $0.id > 0 ? $0.id : nil }
        guard seriesId != nil || total >= MangaContinueReadingStore.minimumStandalonePageCount else { return }
        let liveScope = runtime.auth.activeScopeSnapshot, clampedPage = min(max(page, 0), max(0, total - 1))
        let cover = [detail.imageUrls.large, detail.imageUrls.medium, detail.imageUrls.squareMedium, detail.detailURL(pageIndex: 0, quality: 1)].first { !$0.isEmpty && !$0.hasPrefix("/") }
        if lastRecordedMangaPage == clampedPage {
            if let cover { runtime.mangaContinueReadingStore.updateCoverURL(cover, forIllustId: detail.id, liveScope: liveScope) }
            return
        }
        lastRecordedMangaPage = clampedPage
        let entry = MangaContinueReadingStore.Entry(
            illustId: detail.id, seriesId: seriesId, seriesTitle: detail.series?.title, title: detail.title,
            authorId: detail.user.id, authorName: detail.user.name, coverURL: cover, pageIndex: clampedPage,
            pageCount: total, isNsfw: detail.isNsfw, isR18G: detail.isR18G, isSpoiler: detail.isSpoiler,
            isAI: detail.isAI, tags: detail.tags.map(\.name), hasContentMetadata: true
        )
        runtime.mangaContinueReadingStore.record(
            entry, liveScope: liveScope, expectedScope: mangaProgressOrigin?.scope,
            expectedClearEpoch: mangaProgressOrigin?.clearEpoch, expectedDeletionVersion: mangaProgressOrigin?.deletionVersion
        )
    }

    // MARK: - Image Load, Neighbor Prefetch & Comic Translation Trigger

    private func handleLoadedCGImage(_ cgImage: CGImage, for loadedPage: Int, illust: PixivIllust) {
        guard loadedPage == pageIndex else { return }
        currentPageCGImage = cgImage; currentLoadedImagePage = loadedPage
        neighborPrefetchTask?.cancel()
        let count = illust.pageCountNormalized()
        guard count > 1 else { return }
        let quality = resolvedDisplayQuality(for: illust)
        let urls = [loadedPage + 1, loadedPage - 1].filter { $0 >= 0 && $0 < count }.map { illust.detailURL(pageIndex: $0, quality: quality) }
        guard !urls.isEmpty else { return }
        let pipeline = appState.runtime.imagePipeline
        neighborPrefetchTask = Task.detached(priority: .utility) {
            for url in urls { guard !Task.isCancelled else { return }; _ = try? await pipeline.fetchImageData(for: url) }
        }
    }

    private func handleImageTranslateTap(for illust: PixivIllust) {
        guard isImageTranslationAvailable else { translationSession.cancel(endAutoSession: true); return }
        if translationSession.showOverlay || translationSession.isTranslating {
            translationSession.cancel(endAutoSession: true); return
        }
        startComicTranslation(for: illust, page: pageIndex, userInitiated: true)
    }

    private func startComicTranslation(for illust: PixivIllust, page: Int, userInitiated: Bool) {
        let initialCG = (currentLoadedImagePage == page) ? currentPageCGImage : nil
        translationSession.start(
            illust: illust, page: page, displayQuality: resolvedDisplayQuality(for: illust),
            initialImage: initialCG, userInitiated: userInitiated, pipeline: appState.runtime.imagePipeline,
            noTextMessage: appState.l10n("image_translation_no_text", fallback: "未检测到可翻译文字"),
            onToast: { msg, isError in appState.showToast(msg, isError: isError) }
        )
    }

    // MARK: - Actions (Bookmark, Context Menu, Copy, PDF Export)

    private func toggleBookmark(forcePrivate: Bool?) {
        guard let current = illust, !isUpdatingBookmark else { return }
        isUpdatingBookmark = true
        Task { @MainActor in defer { isUpdatingBookmark = false }; illust?.isBookmarked = await appState.toggleIllustBookmark(current, forcePrivate: forcePrivate) }
    }

    private func handleCanvasContextAction(_ action: MacCanvasContextAction) {
        guard let illust else { return }
        switch action {
        case .saveCurrentOriginal:
            let targetPage = pageIndex
            Task { @MainActor in
                do { _ = try await appState.runtime.saveArtwork(illustId: illust.id, pageIndex: targetPage); appState.showToast(appState.l10n("queued_download", fallback: "已加入下载队列")) }
                catch { appState.showToast(error.localizedDescription, isError: true) }
            }
        case .copyCurrentOriginal: copyCurrentOriginalImage()
        case .reverseImageSearch:
            if let url = URL(string: illust.detailURL(pageIndex: pageIndex, quality: 1)) { appState.pendingReverseSearchImageURL = url; appState.selectedSection = .reverseSearch }
        }
    }
    private func copyCurrentOriginalImage() {
        guard let illust else { return }
        let urlString = illust.originalImageURL(at: pageIndex) ?? illust.detailURL(pageIndex: pageIndex, quality: 2), pipeline = appState.runtime.imagePipeline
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
        let text = [illust.title, "\(illust.user.name) (ID: \(illust.user.id))", "Illust ID: \(illust.id)", tagsLine.isEmpty ? nil : tagsLine, "https://www.pixiv.net/artworks/\(illust.id)"].compactMap { $0 }.joined(separator: "\n")
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); appState.showToast(appState.l10n("copied", fallback: "已复制作品信息"))
    }
    private func exportMultiPagePDF(for illust: PixivIllust) {
        let count = illust.pageCountNormalized(); guard count > 1, !isExportingPDF else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.pdf]; panel.canCreateDirectories = true
        let safeTitle = illust.title.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        panel.nameFieldStringValue = (safeTitle.isEmpty ? "PixAP_\(illust.id)" : "\(safeTitle)_\(illust.id)") + ".pdf"
        guard panel.runModal() == .OK, let destinationURL = panel.url else { return }
        isExportingPDF = true; let pipeline = appState.runtime.imagePipeline
        let urls = (0..<count).map { illust.originalImageURL(at: $0) ?? illust.detailURL(pageIndex: $0, quality: 2) }
        Task { @MainActor in
            defer { isExportingPDF = false }
            do {
                let pdf = PDFDocument(); var pageNumber = 0
                for urlString in urls {
                    guard !Task.isCancelled else { return }
                    let data = try await pipeline.fetchImageData(for: urlString)
                    if let image = NSImage(data: data), let page = PDFPage(image: image) { pdf.insert(page, at: pageNumber); pageNumber += 1 }
                }
                guard pageNumber > 0, pdf.write(to: destinationURL) else { throw CocoaError(.fileWriteUnknown) }
                appState.showToast(appState.l10n("pdf_exported", fallback: "PDF 导出成功")); MacFinderSaveManager.shared.revealFile(at: destinationURL)
            } catch { appState.showToast(error.localizedDescription, isError: true) }
        }
    }
}

// MARK: - Comic Page Translation & Auto-Swipe Prefetch Session

@MainActor
private final class MacComicPageTranslationSession: ObservableObject {
    @Published private(set) var showOverlay = false
    @Published private(set) var isTranslating = false
    @Published private(set) var isAutoSessionActive = false
    @Published private(set) var cacheRevision: UInt64 = 0

    private enum CachedPage {
        case translated([MacComicRenderedBlock], AppLanguagePolicy), noText(AppLanguagePolicy, fromPrefetch: Bool)
        var targetLanguage: AppLanguagePolicy { switch self { case .translated(_, let l), .noText(let l, _): return l } }
    }
    private enum Outcome { case translated([MacComicRenderedBlock], AppLanguagePolicy), noText(AppLanguagePolicy), failed(Error?, Bool), cancelled }
    private struct InFlight { let id: UUID; let targetLanguage: AppLanguagePolicy; let task: Task<Outcome, Never> }

    private var cacheByPage: [Int: CachedPage] = [:], inFlight: [Int: InFlight] = [:]
    private var activeTask: Task<Void, Never>?, prefetchTask: Task<Void, Never>?
    private var generation: UInt64 = 0, cacheEpoch: UInt64 = 0

    var targetLanguage: AppLanguagePolicy { let raw = TranslationSettingsStore.shared.currentLanguage; return raw.isJapanese ? .zhCN : raw }
    private var autoSwipeEnabled: Bool { TranslationService.shared.isImageTranslationEnabled && TranslationSettingsStore.shared.autoTranslateImagesOnSwipe }
    private var prefetchCount: Int { autoSwipeEnabled ? min(max(TranslationSettingsStore.shared.imagePrefetchPages, 0), TranslationSettingsStore.maxImagePrefetchPages) : 0 }

    func renderedBlocks(for page: Int) -> [MacComicRenderedBlock] {
        guard case let .translated(blocks, lang) = cacheByPage[page], lang == targetLanguage else { return [] }; return blocks
    }
    func resetAll() { cancel(endAutoSession: true); cacheByPage.removeAll(); cacheEpoch &+= 1; cacheRevision &+= 1 }
    func cancel(endAutoSession: Bool) {
        generation &+= 1; activeTask?.cancel(); activeTask = nil; prefetchTask?.cancel(); prefetchTask = nil; isTranslating = false; showOverlay = false
        if endAutoSession { isAutoSessionActive = false; inFlight.values.forEach { $0.task.cancel() }; inFlight.removeAll() }
    }
    func handleLanguageChanged(_ newLang: AppLanguagePolicy) {
        let eff = newLang.isJapanese ? AppLanguagePolicy.zhCN : newLang
        if cacheByPage.values.contains(where: { $0.targetLanguage != eff }) { cacheByPage.removeAll(); cacheEpoch &+= 1; cacheRevision &+= 1 }
        for (idx, e) in inFlight where e.targetLanguage != eff { e.task.cancel(); inFlight.removeValue(forKey: idx) }
    }
    func cancelOutOfWindow(currentPage: Int, totalPages: Int, keepCurrent: Bool) {
        prefetchTask?.cancel(); prefetchTask = nil
        let allowed: ClosedRange<Int>? = keepCurrent ? currentPage...min(max(currentPage, totalPages - 1), currentPage + prefetchCount) : nil
        for (idx, e) in inFlight where !(allowed?.contains(idx) ?? false) { e.task.cancel(); inFlight.removeValue(forKey: idx) }
    }

    // 用户决策：图片翻译采用单次 VLM 端到端翻译与定位 + 客户端局部像素擦除和 CoreText 竖/横排嵌字；开启「自动图片翻译」后支持翻页自动翻译与后台预译 1~5 页。
    func start(illust: PixivIllust, page: Int, displayQuality: Int, initialImage: CGImage?, userInitiated: Bool, pipeline: PixAPImagePipeline, noTextMessage: String, onToast: @escaping (String, Bool) -> Void) {
        guard !illust.isUgoira else { return }
        if userInitiated { isAutoSessionActive = autoSwipeEnabled }
        generation &+= 1; let gen = generation, lang = targetLanguage
        activeTask?.cancel(); activeTask = nil; prefetchTask?.cancel(); prefetchTask = nil; showOverlay = true
        if let hit = cachedOutcome(at: page, lang: lang, retryPrefetchNoText: userInitiated) {
            isTranslating = false; apply(hit, illust: illust, page: page, quality: displayQuality, userInitiated: userInitiated, pipeline: pipeline, noTextMessage: noTextMessage, onToast: onToast); return
        }
        isTranslating = true
        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let out = await self.runInFlight(illust: illust, page: page, quality: displayQuality, initialImage: initialImage, lang: lang, isCurrent: true, retryNoText: userInitiated, pipeline: pipeline)
            guard !Task.isCancelled, self.generation == gen else { return }
            self.activeTask = nil; self.isTranslating = false
            self.apply(out, illust: illust, page: page, quality: displayQuality, userInitiated: userInitiated, pipeline: pipeline, noTextMessage: noTextMessage, onToast: onToast)
        }
    }

    func schedulePrefetch(illust: PixivIllust, from page: Int, quality: Int, pipeline: PixAPImagePipeline) {
        prefetchTask?.cancel(); prefetchTask = nil
        let total = illust.pageCountNormalized(), count = prefetchCount
        guard !illust.isUgoira, isAutoSessionActive, showOverlay, total > 1, count > 0, page + 1 <= min(total - 1, page + count) else { return }
        cancelOutOfWindow(currentPage: page, totalPages: total, keepCurrent: true)
        let lang = targetLanguage, range = (page + 1)...min(total - 1, page + count)
        prefetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for idx in range {
                guard !Task.isCancelled, self.isAutoSessionActive, self.showOverlay, self.prefetchCount > 0 else { return }
                if let c = self.cacheByPage[idx], c.targetLanguage == lang { continue }
                if case .failed(_, true) = await self.runInFlight(illust: illust, page: idx, quality: quality, initialImage: nil, lang: lang, isCurrent: false, retryNoText: false, pipeline: pipeline) { return }
            }
        }
    }

    private func cachedOutcome(at page: Int, lang: AppLanguagePolicy, retryPrefetchNoText: Bool) -> Outcome? {
        guard let c = cacheByPage[page], c.targetLanguage == lang else { return nil }
        switch c {
        case .translated(let b, let l): return .translated(b, l)
        case .noText(let l, let fromPrefetch): return (retryPrefetchNoText && fromPrefetch) ? nil : .noText(l)
        }
    }

    private func apply(_ out: Outcome, illust: PixivIllust, page: Int, quality: Int, userInitiated: Bool, pipeline: PixAPImagePipeline, noTextMessage: String, onToast: (String, Bool) -> Void) {
        switch out {
        case .cancelled: return
        case .translated(_, let lang):
            guard lang == targetLanguage else { cancel(endAutoSession: !isAutoSessionActive); return }
            showOverlay = true; schedulePrefetch(illust: illust, from: page, quality: quality, pipeline: pipeline)
        case .noText:
            if isAutoSessionActive { if userInitiated { onToast(noTextMessage, false) }; schedulePrefetch(illust: illust, from: page, quality: quality, pipeline: pipeline) }
            else { showOverlay = false; onToast(noTextMessage, false) }
        case .failed(let error, let isFatal):
            if isFatal || !isAutoSessionActive { cancel(endAutoSession: true) }
            if let error { onToast(error.localizedDescription, true) }
        }
    }

    private func runInFlight(illust: PixivIllust, page: Int, quality: Int, initialImage: CGImage?, lang: AppLanguagePolicy, isCurrent: Bool, retryNoText: Bool, pipeline: PixAPImagePipeline) async -> Outcome {
        if let hit = cachedOutcome(at: page, lang: lang, retryPrefetchNoText: retryNoText) { return hit }
        if let existing = inFlight[page] {
            if existing.targetLanguage == lang { return await existing.task.value }
            existing.task.cancel(); inFlight.removeValue(forKey: page)
        }
        let ctx = TranslationContext(artworkTitle: illust.title, knownTags: illust.tags.map(\.name), isR18: illust.isNsfw)
        let fetchURL = illust.detailURL(pageIndex: page, quality: quality), epoch = cacheEpoch, id = UUID()
        let task = Task<Outcome, Never> { @MainActor [weak self] in
            defer { if self?.inFlight[page]?.id == id { self?.inFlight.removeValue(forKey: page) } }
            let src: CGImage?
            if let initialImage { src = initialImage } else {
                do {
                    let data = try await pipeline.fetchImageData(for: fetchURL); guard !Task.isCancelled else { return .cancelled }
                    let w = Task.detached(priority: isCurrent ? .userInitiated : .utility) { MacImageLoaderCache.downsampleToCGImage(data: data, maxPixelSize: 2560) }
                    src = await withTaskCancellationHandler { await w.value } onCancel: { w.cancel() }
                } catch { return Task.isCancelled ? .cancelled : .failed(error, false) }
            }
            guard !Task.isCancelled else { return .cancelled }; guard let src else { return .failed(nil, false) }
            let blocks: [ImageTranslationBlock]
            do { blocks = try await TranslationService.shared.translateImage(src, context: ctx).blocks }
            catch let err as TranslationClientError {
                let isFatal: Bool = switch err { case .unauthorized, .visionUnsupported: true; default: false }; return .failed(err, isFatal)
            } catch { return Task.isCancelled ? .cancelled : .failed(error, false) }
            guard !Task.isCancelled else { return .cancelled }
            guard !blocks.isEmpty else {
                if self?.cacheEpoch == epoch { self?.cacheByPage[page] = .noText(lang, fromPrefetch: !isCurrent); self?.cacheRevision &+= 1 }; return .noText(lang)
            }
            let w = Task.detached(priority: isCurrent ? .userInitiated : .utility) { MacComicBubbleSurfaceAnalyzer.analyze(blocks: blocks, in: src) }
            let rendered = await withTaskCancellationHandler { await w.value } onCancel: { w.cancel() }
            guard !Task.isCancelled else { return .cancelled }
            if self?.cacheEpoch == epoch { self?.cacheByPage[page] = .translated(rendered, lang); self?.cacheRevision &+= 1 }
            return .translated(rendered, lang)
        }
        inFlight[page] = InFlight(id: id, targetLanguage: lang, task: task)
        return await task.value
    }
}

// MARK: - Telegram-Style Instant Borderless Pure-Black Fullscreen Lightbox

private final class MacBorderlessKeyWindow: NSWindow {
    var onEscapeKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscapeKey?()
    }
}

@MainActor
private final class MacArtworkLightboxPresenter: ObservableObject {
    private var window: MacBorderlessKeyWindow?
    private var keyMonitor: Any?
    private var onDismissCallback: (() -> Void)?

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    func present<Content: View>(content: Content, onDismiss: @escaping () -> Void) {
        dismiss(animated: false)
        onDismissCallback = onDismiss

        let screen = NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let win = MacBorderlessKeyWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = true
        win.backgroundColor = .black
        win.level = .statusBar
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        win.isReleasedWhenClosed = false
        win.hasShadow = false
        win.alphaValue = 0
        win.contentView = NSHostingView(rootView: content)
        win.onEscapeKey = { [weak self] in
            self?.dismiss(animated: true)
        }
        window = win

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let activeWin = self.window, activeWin.isKeyWindow else { return event }
            if event.keyCode == 53 { // Esc
                self.dismiss(animated: true)
                return nil
            }
            return event
        }

        win.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            win.animator().alphaValue = 1
        }
    }

    func dismiss(animated: Bool) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        guard let win = window else { return }
        window = nil
        let cb = onDismissCallback
        onDismissCallback = nil

        let finish: () -> Void = {
            win.orderOut(nil)
            win.contentView = nil
            cb?()
        }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                win.animator().alphaValue = 0
            }, completionHandler: finish)
        } else {
            finish()
        }
    }
}

private struct MacArtworkLightboxOverlayView: View {
    @EnvironmentObject private var appState: MacAppState
    let illust: PixivIllust
    let displayQuality: Int
    let isMangaRTL: Bool
    @Binding var pageIndex: Int
    @ObservedObject var translationSession: MacComicPageTranslationSession
    let onSaveAll: () -> Void
    let onContextAction: (MacCanvasContextAction) -> Void
    let onLoadedCGImage: (CGImage, Int) -> Void
    let onDismiss: () -> Void

    @State private var zoomCommand: MacZoomCommand?
    @State private var liveZoomScale: CGFloat = 1.0
    @State private var isChromeHidden = false

    private var totalPages: Int { illust.pageCountNormalized() }
    private var canStepLeft: Bool { isMangaRTL ? pageIndex < totalPages - 1 : pageIndex > 0 }
    private var canStepRight: Bool { isMangaRTL ? pageIndex > 0 : pageIndex < totalPages - 1 }
    private var activeRenderedBlocks: [MacComicRenderedBlock] {
        _ = translationSession.cacheRevision
        return translationSession.renderedBlocks(for: pageIndex)
    }

    private func stepPage(by delta: Int) {
        guard totalPages > 1, delta != 0 else { return }
        let target = min(max(0, pageIndex + delta), totalPages - 1)
        if target != pageIndex { pageIndex = target }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if illust.isUgoira {
                MacUgoiraPlayerView(
                    illust: illust,
                    onContextAction: onContextAction,
                    onSingleClick: { withAnimation(.easeInOut(duration: 0.18)) { isChromeHidden.toggle() } }
                )
            } else {
                MacZoomableImageCanvas(
                    displayURL: illust.detailURL(pageIndex: pageIndex, quality: displayQuality),
                    originalURL: illust.originalImageURL(at: pageIndex),
                    zoomCommand: $zoomCommand,
                    renderedBlocks: activeRenderedBlocks,
                    targetLanguage: translationSession.targetLanguage,
                    showTranslationOverlay: translationSession.showOverlay,
                    isMangaRTL: isMangaRTL,
                    onLoadedCGImage: { onLoadedCGImage($0, pageIndex) },
                    onContextAction: onContextAction,
                    onSingleClick: { withAnimation(.easeInOut(duration: 0.18)) { isChromeHidden.toggle() } },
                    onScrollWheelPageTurn: totalPages > 1 ? { stepPage(by: $0) } : nil,
                    onZoomScaleChanged: { liveZoomScale = $0 }
                )
                .id("lightbox-\(illust.id)-\(pageIndex)-\(displayQuality)")
            }

            // Top-right crisp close button
            VStack {
                HStack {
                    if totalPages > 1 {
                        Text("\(pageIndex + 1) / \(totalPages)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .glassEffect(.regular, in: .capsule)
                    }
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .help(appState.l10n("exit_fullscreen", fallback: "退出全屏") + " (Esc)")
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)
                Spacer()
            }
            .opacity(isChromeHidden ? 0 : 1)
            .allowsHitTesting(!isChromeHidden)

            if !illust.isUgoira && totalPages > 1 {
                HStack {
                    if canStepLeft {
                        Button { stepPage(by: isMangaRTL ? 1 : -1) } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .padding(.leading, 20)
                    }
                    Spacer()
                    if canStepRight {
                        Button { stepPage(by: isMangaRTL ? -1 : 1) } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .padding(.trailing, 20)
                    }
                }
                .opacity(isChromeHidden ? 0 : 1)
                .allowsHitTesting(!isChromeHidden)
            }

            // Bottom compact Liquid Glass bar
            VStack {
                Spacer()
                HStack(spacing: 12) {
                    Button(action: onSaveAll) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help(appState.l10n("save_all_pages", fallback: "保存全部原图"))

                    if !illust.isUgoira {
                        Divider().frame(height: 16).opacity(0.35)
                        HStack(spacing: 4) {
                            Button { zoomCommand = .zoomOut } label: { Image(systemName: "minus.magnifyingglass").font(.system(size: 14, weight: .medium)).frame(width: 26, height: 26) }
                                .buttonStyle(.plain)
                            Button { zoomCommand = .reset } label: {
                                Text("\(Int((liveZoomScale * 100).rounded()))%")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .frame(minWidth: 42, minHeight: 26)
                            }
                            .buttonStyle(.plain)
                            Button { zoomCommand = .zoomIn } label: { Image(systemName: "plus.magnifyingglass").font(.system(size: 14, weight: .medium)).frame(width: 26, height: 26) }
                                .buttonStyle(.plain)
                        }
                    }

                    Divider().frame(height: 16).opacity(0.35)

                    Button(action: onDismiss) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 14.5, weight: .medium))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help(appState.l10n("exit_fullscreen", fallback: "退出全屏") + " (Esc)")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 22)
            }
            .opacity(isChromeHidden ? 0 : 1)
            .allowsHitTesting(!isChromeHidden)

            // Hidden keyboard shortcuts inside lightbox
            Group {
                Button("") { stepPage(by: isMangaRTL ? 1 : -1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { stepPage(by: isMangaRTL ? -1 : 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("") { zoomCommand = .zoomIn }.keyboardShortcut("+", modifiers: .command)
                Button("") { zoomCommand = .zoomIn }.keyboardShortcut("=", modifiers: .command)
                Button("") { zoomCommand = .zoomOut }.keyboardShortcut("-", modifiers: .command)
                Button("") { zoomCommand = .reset }.keyboardShortcut("0", modifiers: .command)
                Button("") { onDismiss() }.keyboardShortcut(.escape, modifiers: [])
            }
            .labelsHidden().frame(width: 0, height: 0).opacity(0.001).allowsHitTesting(false)
        }
        .onChange(of: pageIndex) { _, _ in
            liveZoomScale = 1.0
        }
    }
}
