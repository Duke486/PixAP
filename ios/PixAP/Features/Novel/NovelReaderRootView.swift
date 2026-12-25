import CoreText
import PixAPCore
import SwiftUI
import UIKit

// MARK: - SwiftUI Reader Surface

enum NovelReaderCopy {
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

struct NovelReaderRootView: View {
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
    @State private var subscriptionMenuRevision: UInt64 = 0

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
        if let screen = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.screen {
            return Double(screen.brightness)
        }
        return 0.5
    }

    private func applyScreenBrightness(_ value: Double) {
        if let screen = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.screen {
            screen.brightness = CGFloat(min(max(value, 0.05), 1.0))
        }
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
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { note in
            let cat = AppSettingsStore.changeCategory(from: note)
            if cat.contains(.other) || cat.contains(.language) {
                subscriptionMenuRevision &+= 1
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSubscriptionListsDidChange)) { _ in
            subscriptionMenuRevision &+= 1
        }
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
                .presentationDragIndicator(.visible)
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

    @ViewBuilder
    private func novelTagChip(_ tag: PixivTag) -> some View {
        let _ = subscriptionMenuRevision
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

        let chipLabel = Text("#\(displayText)")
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

        if PixAPRuntime.shared.settings.subscriptionListsEnabled {
            Menu {
                SubscriptionSwiftUITagMenuContent(
                    rawTag: tag.name,
                    displayName: displayText != tag.name ? displayText : tag.translatedName,
                    sourceMode: .novel,
                    onSearch: { onOpenTag(tag.name) },
                    onCopy: {
                        UIPasteboard.general.string = tag.name
                        NativeHUD.showSuccess(novelReaderL10n("copied_to_clipboard", fallback: "已复制到剪贴板"))
                    }
                )
                if !viewModel.isEphemeralPreview {
                    Divider()
                    Button(novelReaderL10n("mute_tag", fallback: "屏蔽标签"), role: .destructive) {
                        _ = try? PixAPRuntime.shared.muteStore.addBanTag(
                            name: tag.name,
                            translateName: tag.translatedName ?? ""
                        )
                        NativeHUD.showInfo(novelReaderL10nFormat("novel_tag_muted_format", fallback: "已屏蔽标签 #%@", tag.name))
                    }
                }
            } label: {
                chipLabel
            }
            .buttonStyle(.plain)
            .contextMenu {
                SubscriptionSwiftUITagMenuContent(
                    rawTag: tag.name,
                    displayName: displayText != tag.name ? displayText : tag.translatedName,
                    sourceMode: .novel,
                    onSearch: { onOpenTag(tag.name) },
                    onCopy: {
                        UIPasteboard.general.string = tag.name
                        NativeHUD.showSuccess(novelReaderL10n("copied_to_clipboard", fallback: "已复制到剪贴板"))
                    }
                )
                if !viewModel.isEphemeralPreview {
                    Divider()
                    Button(novelReaderL10n("mute_tag", fallback: "屏蔽标签"), role: .destructive) {
                        _ = try? PixAPRuntime.shared.muteStore.addBanTag(
                            name: tag.name,
                            translateName: tag.translatedName ?? ""
                        )
                        NativeHUD.showInfo(novelReaderL10nFormat("novel_tag_muted_format", fallback: "已屏蔽标签 #%@", tag.name))
                    }
                }
            }
        } else {
            Button {
                onOpenTag(tag.name)
            } label: {
                chipLabel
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
                    bilingualAutoSplitLong: viewModel.bilingualAutoSplitLongParagraphs,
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
                    onToggleBilingualAutoSplitLong: {
                        viewModel.toggleBilingualAutoSplitLongParagraphs()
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
