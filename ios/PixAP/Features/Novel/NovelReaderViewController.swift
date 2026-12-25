import CoreText
import PixAPCore
import SwiftUI
import UIKit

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
        bypassContentFilter: Bool = false,
        ephemeralSample: (novel: PixivNovel, webData: PixivNovelWebResponse)? = nil
    ) {
        self.viewModel = NovelReaderViewModel(
            novelId: novelId,
            preloadedNovel: preloadedNovel,
            startInReader: startInReader,
            initialPage: initialPage,
            allowAI: allowAI,
            bypassContentFilter: bypassContentFilter,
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
        if let prev = viewModel.webData?.seriesNavigation?.prevNovel, prev.viewable {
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
        if let next = viewModel.webData?.seriesNavigation?.nextNovel, next.viewable {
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
        PixAPProfileZoomPresenter.present(UserProfileViewController(userId: userId, entrySourceMode: .novel), userId: userId, from: self)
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
        let vc = SearchResultViewController(word: tag, initialDomainIndex: 2)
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
