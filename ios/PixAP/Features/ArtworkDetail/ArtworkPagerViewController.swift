import PixAPCore
import UIKit

/// Horizontal paging container for native artwork detail screens.
///
/// Swiping left/right moves seamlessly across artworks in the active feed,
/// auto-triggers `requestMoreArtworksForPager()` near the tail, and keeps
/// `currentArtworkID` up to date so the parent feed's native zoom transition
/// dynamically flies back into the newly viewed card on dismiss.
final class ArtworkPagerViewController: UIViewController,
    UIPageViewControllerDataSource,
    UIPageViewControllerDelegate,
    UIGestureRecognizerDelegate,
    PixAPEdgeSwipeBackControlling {

    var allowsEdgeSwipeBack: Bool {
        activeDetailController?.isBlockingInteractionForMultiPageJumpGuide != true
    }

    private var items: [ArtworkCardItem]
    private var currentIndex: Int
    private let nsfwMode: String
    private var pendingInitialMangaPageIndex: Int
    private weak var zoomSource: ArtworkZoomSourceProviding?

    private let pageVC: UIPageViewController
    private var pullDownPan: UIPanGestureRecognizer?
    private var zoomEdgeGate: PixAPZoomEdgeHotZoneGateGesture?
    private let zoomEdgeDismissDriver = PixAPZoomEdgeDismissDriver()
    private weak var initialZoomSourceView: UIView?
    private var fallbackRightEdgePan: UIScreenEdgePanGestureRecognizer?
    private var settingsObserver: NSObjectProtocol?
    private var bookmarkObserver: NSObjectProtocol?
    private var lastAppliedPageScrollEnabled: Bool?
    private var needsPageCacheInvalidation = false
    #if targetEnvironment(macCatalyst)
    private let macPrevArtworkButton = UIButton(type: .system)
    private let macNextArtworkButton = UIButton(type: .system)
    #endif
    var zoomAnchorCleanup: (() -> Void)?
    /// Optional callback notifying the presenting feed immediately (0ms optimistic / rollback)
    /// when bookmark state changes inside the detail pager.
    var onBookmarkChanged: ((Int, Bool) -> Void)?

    // 用户决策：详情页邻页预取严格让位于本页（尤其多图作品），仅在本页首屏/可见图片加载空闲后轻量预取 1 个邻页的首图预览，禁止过度预载。
    private var neighborPrefetchDebounce: DispatchWorkItem?
    private var neighborPrefetchTask: Task<Void, Never>?
    private var neighborPrefetchImageToken: UUID?
    private var prefetchedNeighborArtworkID: Int?
    private weak var observedDetailController: ArtworkDetailViewController?

    deinit {
        neighborPrefetchDebounce?.cancel()
        neighborPrefetchTask?.cancel()
        if let token = neighborPrefetchImageToken {
            NativeArtworkImageLoader.shared.cancel(token)
        }
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = bookmarkObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let cleanup = zoomAnchorCleanup {
            zoomAnchorCleanup = nil
            DispatchQueue.main.async { cleanup() }
        }
    }

    var currentArtworkID: Int {
        guard items.indices.contains(currentIndex) else { return items.first?.id ?? 0 }
        return items[currentIndex].id
    }

    var activeDetailController: ArtworkDetailViewController? {
        pageVC.viewControllers?.first as? ArtworkDetailViewController
    }

    private var pageScrollView: UIScrollView? {
        pageVC.view.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView
    }

    private var canSwipeBetweenArtworks: Bool {
        PixAPRuntime.shared.settings.swipeChangeArtwork
            && items.count > 1
            && (activeDetailController?.isBlockingInteractionForMultiPageJumpGuide != true)
    }

    // 用户决策：多图详情页「下翻直达简介」聚光引导预锁定与显示期间，阻止 `.zoom` 交互下拉/边缘手势直接关闭页面绕过引导；
    // 作品详情页使用热区分区兼顾「左右边缘滑动返回」与「中间安全区左右滑动切换作品」：
    // - 左边缘 48pt 向右滑、右边缘 48pt 向左滑（开启允许右侧返回时）保留预见性底层透视与一镜到底回弹；
    // - 画面中间安全区（及未开启右侧返回时的右边缘）水平滑动全部让位于作品分页器；
    // - 纵向向下拖拽严格校验触摸点所在滚动视图位于顶部，禁止页面未在顶部时下滑直接关闭。
    func makeZoomOptions() -> UIViewController.Transition.ZoomOptions {
        initialZoomSourceView = zoomSource?.sourceImageView(forArtworkID: currentArtworkID)
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { [weak self] context in
            guard let self, let detail = self.activeDetailController else { return context.willBegin }
            if detail.isBlockingInteractionForMultiPageJumpGuide {
                return false
            }
            let dx = context.velocity.dx
            let dy = context.velocity.dy
            let absDx = abs(dx)
            let absDy = abs(dy)
            let nativeLeftWidth = PixAPZoomEdgeHotZoneGateGesture.nativeSystemLeftEdgeWidth

            if self.zoomEdgeGate?.activeEdge == .right || (dx < 0 && absDx >= absDy * 0.6) {
                return false
            }

            let isNativeLeftEdge = (self.zoomEdgeGate?.activeEdge == .left && (self.zoomEdgeGate?.touchDownLocation.x ?? 999) <= nativeLeftWidth)
                || context.location.x <= nativeLeftWidth
            if isNativeLeftEdge && ((dx > 0 && dx >= absDy * 0.6) || (context.willBegin && dx >= 0 && absDy < 1)) {
                return true
            }
            if self.zoomEdgeGate?.activeEdge == .left {
                return false
            }

            guard context.willBegin else { return false }
            if self.canSwipeBetweenArtworks {
                guard dy > 0 && dy >= absDx else {
                    return false
                }
                let pointInDetail = detail.view.convert(context.location, from: self.view)
                return detail.isScrolledToTop(at: pointInDetail)
            }
            let pointInDetail = detail.view.convert(context.location, from: self.view)
            return detail.isScrolledToTop(at: pointInDetail)
        }
        return options
    }

    init(
        items: [ArtworkCardItem],
        initialIndex: Int,
        nsfwMode: String,
        zoomSource: ArtworkZoomSourceProviding?,
        initialMangaPageIndex: Int = 0
    ) {
        self.items = items
        self.currentIndex = min(max(0, initialIndex), max(0, items.count - 1))
        self.nsfwMode = nsfwMode
        self.pendingInitialMangaPageIndex = max(0, initialMangaPageIndex)
        self.zoomSource = zoomSource
        self.pageVC = UIPageViewController(
            transitionStyle: .scroll,
            navigationOrientation: .horizontal,
            options: [.interPageSpacing: 16]
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground

        addChild(pageVC)
        pageVC.view.frame = view.bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageVC.dataSource = self
        pageVC.delegate = self
        view.addSubview(pageVC.view)
        pageVC.didMove(toParent: self)

        if let first = makeDetailController(at: currentIndex) {
            pageVC.setViewControllers([first], direction: .forward, animated: false)
            bindActiveDetailForNeighborPrefetch(first)
        }

        #if targetEnvironment(macCatalyst)
        buildMacArtworkNavigationButtons()
        #endif

        // Install interactive dismiss gestures:
        // - When opened with UIKit `.zoom` (`preferredTransition != nil`): install ONLY the passive
        //   `PixAPZoomEdgeHotZoneGateGesture` so left/right edge hot zones yield inner scroll views
        //   directly to UIKit's native `.zoom` interactive dismiss (100% live predictive backdrop +
        //   一镜到底 fly-back), never replacing `.zoom` with a black-backdrop fallback pan.
        // - When opened without `.zoom` (`preferredTransition == nil`): use the shared parallax
        //   `enableModalEdgeSwipeBack()` plus fallback pull-down and optional right-edge dismiss.
        if preferredTransition == nil {
            enableModalEdgeSwipeBack()
            installFallbackPullDownDismissGesture()
            installFallbackRightEdgeDismissGesture()
        } else {
            installZoomEdgeHotZoneGate()
        }

        syncGestureSettings()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.syncGestureSettings()
        }
        bookmarkObserver = NotificationCenter.default.addObserver(
            forName: .pixapIllustBookmarkDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let event = IllustBookmarkSyncCoordinator.parseEvent(from: notification) else { return }
            for idx in self.items.indices where self.items[idx].id == event.illustId {
                if self.items[idx].isBookmarked != event.isBookmarked {
                    self.items[idx] = self.items[idx].withBookmarked(event.isBookmarked)
                }
            }
        }
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        if let active = activeDetailController, active.isPrimaryMediaIdle {
            scheduleNeighborPrefetchIfIdle(for: active)
        }
        requestMoreArtworksIfNearTail(index: currentIndex)
    }

    @objc func previousArtworkCommand() {
        guard activeDetailController?.isBlockingInteractionForMultiPageJumpGuide != true else { return }
        let target = currentIndex - 1
        guard items.indices.contains(target), let vc = makeDetailController(at: target) else { return }
        cancelNeighborPrefetch()
        prefetchedNeighborArtworkID = nil
        currentIndex = target
        pageVC.setViewControllers([vc], direction: .reverse, animated: !UIAccessibility.isReduceMotionEnabled)
        bindActiveDetailForNeighborPrefetch(vc)
        #if targetEnvironment(macCatalyst)
        updateMacArtworkArrowVisibility()
        #endif
    }

    @objc func nextArtworkCommand() {
        guard activeDetailController?.isBlockingInteractionForMultiPageJumpGuide != true else { return }
        let target = currentIndex + 1
        guard items.indices.contains(target), let vc = makeDetailController(at: target) else { return }
        cancelNeighborPrefetch()
        prefetchedNeighborArtworkID = nil
        currentIndex = target
        pageVC.setViewControllers([vc], direction: .forward, animated: !UIAccessibility.isReduceMotionEnabled)
        bindActiveDetailForNeighborPrefetch(vc)
        #if targetEnvironment(macCatalyst)
        updateMacArtworkArrowVisibility()
        #endif
        requestMoreArtworksIfNearTail(index: target)
    }

    @objc func saveActiveArtworkCommand() {
        activeDetailController?.triggerSaveFromKeyboard()
    }

    @objc func toggleBookmarkActiveArtworkCommand() {
        activeDetailController?.triggerToggleBookmarkFromKeyboard()
    }

    @objc func dismissPagerCommand() {
        guard activeDetailController?.isBlockingInteractionForMultiPageJumpGuide != true else { return }
        dismiss(animated: true)
    }

    override func present(
        _ viewControllerToPresent: UIViewController,
        animated flag: Bool,
        completion: (() -> Void)? = nil
    ) {
        let coversScreen = viewControllerToPresent.modalPresentationStyle == .fullScreen
            || viewControllerToPresent.modalPresentationStyle == .overFullScreen
        if coversScreen {
            activeDetailController?.pauseUgoiraForLifecycle()
        }
        super.present(viewControllerToPresent, animated: flag, completion: completion)
    }

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        let wasDismissingChildModal = presentedViewController != nil
        super.dismiss(animated: flag) { [weak self] in
            completion?()
            if wasDismissingChildModal {
                self?.activeDetailController?.syncUgoiraPlaybackState()
                #if targetEnvironment(macCatalyst)
                self?.becomeFirstResponder()
                #endif
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard isBeingDismissed else { return }
        cancelNeighborPrefetch()
        if let tc = transitionCoordinator {
            tc.animate(alongsideTransition: nil) { [weak self] context in
                guard let self else { return }
                if !context.isCancelled {
                    self.performZoomAnchorCleanup()
                }
            }
        } else {
            performZoomAnchorCleanup()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed {
            cancelNeighborPrefetch()
            performZoomAnchorCleanup()
        }
    }

    private func performZoomAnchorCleanup() {
        if let cleanup = zoomAnchorCleanup {
            zoomAnchorCleanup = nil
            cleanup()
        }
    }

    private func syncPageScrollEnabled() {
        let swipeEnabled = canSwipeBetweenArtworks
        let wasEnabled = lastAppliedPageScrollEnabled
        lastAppliedPageScrollEnabled = swipeEnabled
        for subview in pageVC.view.subviews {
            if let sv = subview as? UIScrollView {
                sv.isScrollEnabled = swipeEnabled
            }
        }
        if swipeEnabled && wasEnabled == false {
            invalidatePageCacheIfIdle()
        }
        #if targetEnvironment(macCatalyst)
        updateMacArtworkArrowVisibility()
        #endif
    }

    private func invalidatePageCacheIfIdle() {
        guard isViewLoaded else { return }
        if let sv = pageScrollView, sv.isTracking || sv.isDragging || sv.isDecelerating {
            needsPageCacheInvalidation = true
            return
        }
        needsPageCacheInvalidation = false
        // Clear UIPageViewController's cached nil/stale neighbors (e.g. after tail pagination
        // appends more artworks) without recreating or flickering the visible detail VC.
        pageVC.dataSource = nil
        pageVC.dataSource = self
        for subview in pageVC.view.subviews {
            if let sv = subview as? UIScrollView {
                sv.isScrollEnabled = canSwipeBetweenArtworks
            }
        }
    }

    private func flushPendingPageCacheInvalidationIfNeeded() {
        guard needsPageCacheInvalidation else { return }
        if let sv = pageScrollView, sv.isTracking || sv.isDragging || sv.isDecelerating {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                self?.flushPendingPageCacheInvalidationIfNeeded()
            }
            return
        }
        invalidatePageCacheIfIdle()
    }

    private func requestMoreArtworksIfNearTail(index: Int) {
        guard !items.isEmpty, index >= items.count - 5 else { return }
        zoomSource?.requestMoreArtworksForPager()
    }

    private func syncGestureSettings() {
        syncPageScrollEnabled()
        fallbackRightEdgePan?.isEnabled = PixAPRuntime.shared.settings.artworkRightEdgeBack
    }

    private func installZoomEdgeHotZoneGate() {
        let gate = PixAPZoomEdgeHotZoneGateGesture(target: self, action: #selector(handleZoomEdgeHotZoneGate(_:)))
        gate.delegate = self
        gate.isLeftEdgeEnabled = { [weak self] in
            self?.canTriggerEdgeDismiss == true
        }
        gate.isRightEdgeEnabled = { [weak self] in
            self?.canTriggerRightEdgeDismiss == true
        }
        view.addGestureRecognizer(gate)
        zoomEdgeGate = gate
    }

    private func installFallbackRightEdgeDismissGesture() {
        #if targetEnvironment(macCatalyst)
        return
        #else
        let rightEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleFallbackRightEdgePan(_:)))
        rightEdge.edges = .right
        rightEdge.delegate = self
        rightEdge.isEnabled = PixAPRuntime.shared.settings.artworkRightEdgeBack
        view.addGestureRecognizer(rightEdge)
        fallbackRightEdgePan = rightEdge
        #endif
    }

    private func installFallbackPullDownDismissGesture() {
        let downPan = UIPanGestureRecognizer(target: self, action: #selector(handleFallbackDismissPan(_:)))
        downPan.delegate = self
        view.addGestureRecognizer(downPan)
        pullDownPan = downPan
    }

    private var canTriggerEdgeDismiss: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        // Do NOT block on `transitionCoordinator == nil`: `.zoom` presentation springs keep
        // `transitionCoordinator` non-nil for ~0.8s after tapping even though the page is visually
        // ready. Allowing non-interactive presentation tails to be interrupted matches native left-edge back.
        presentedViewController == nil
            && !isBeingDismissed
            && !zoomEdgeDismissDriver.isTransitioning
            && !(transitionCoordinator?.isInteractive == true)
            && activeDetailController?.isBlockingInteractionForMultiPageJumpGuide != true
        #endif
    }

    private var canTriggerRightEdgeDismiss: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        PixAPRuntime.shared.settings.artworkRightEdgeBack && canTriggerEdgeDismiss
        #endif
    }

    #if targetEnvironment(macCatalyst)
    private func buildMacArtworkNavigationButtons() {
        let lang = PixAPRuntime.shared.settings.language
        configureMacArrowButton(
            macPrevArtworkButton,
            symbol: "chevron.left",
            label: PixAPL10n.text("previous_artwork", language: lang, fallback: "上一作品"),
            action: #selector(previousArtworkCommand)
        )
        configureMacArrowButton(
            macNextArtworkButton,
            symbol: "chevron.right",
            label: PixAPL10n.text("next_artwork", language: lang, fallback: "下一作品"),
            action: #selector(nextArtworkCommand)
        )
        view.addSubview(macPrevArtworkButton)
        view.addSubview(macNextArtworkButton)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            macPrevArtworkButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            macPrevArtworkButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            macPrevArtworkButton.widthAnchor.constraint(equalToConstant: 44),
            macPrevArtworkButton.heightAnchor.constraint(equalToConstant: 44),

            macNextArtworkButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            macNextArtworkButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            macNextArtworkButton.widthAnchor.constraint(equalToConstant: 44),
            macNextArtworkButton.heightAnchor.constraint(equalToConstant: 44),
        ])
        updateMacArtworkArrowVisibility()
    }

    private func configureMacArrowButton(_ button: UIButton, symbol: String, label: String, action: Selector) {
        var config = UIButton.Configuration.glass()
        config.cornerStyle = .capsule
        config.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        button.configuration = config
        button.applyLiquidGlassButtonStyle()
        button.isPointerInteractionEnabled = true
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func updateMacArtworkArrowVisibility() {
        guard isViewLoaded else { return }
        let blocked = activeDetailController?.isBlockingInteractionForMultiPageJumpGuide == true
        let multi = items.count > 1
        macPrevArtworkButton.isHidden = blocked || !multi || currentIndex <= 0
        macNextArtworkButton.isHidden = blocked || !multi || currentIndex >= items.count - 1
        view.bringSubviewToFront(macPrevArtworkButton)
        view.bringSubviewToFront(macNextArtworkButton)
    }
    #endif

    @objc private func handleZoomEdgeHotZoneGate(_ gate: PixAPZoomEdgeHotZoneGateGesture) {
        zoomEdgeDismissDriver.handleGate(
            gate,
            in: self,
            heroAlignment: .top,
            sourceViewProvider: { [weak self] in
                guard let self else { return nil }
                return self.zoomSource?.sourceImageView(forArtworkID: self.currentArtworkID)
            },
            initialSourceView: initialZoomSourceView
        )
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === zoomEdgeGate, let gate = gestureRecognizer as? PixAPZoomEdgeHotZoneGateGesture {
            return gate.evaluateTouch(touch)
        }
        if gestureRecognizer === fallbackRightEdgePan {
            let loc = touch.location(in: view)
            return canTriggerRightEdgeDismiss && loc.x >= view.bounds.width - PixAPZoomEdgeHotZoneGateGesture.hotZoneWidth
        }
        if gestureRecognizer === pullDownPan {
            return activeDetailController?.isBlockingInteractionForMultiPageJumpGuide != true
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === zoomEdgeGate, let gate = gestureRecognizer as? PixAPZoomEdgeHotZoneGateGesture {
            guard canTriggerEdgeDismiss else { return false }
            return gate.matchesInwardDirection(in: view)
        }
        if gestureRecognizer === fallbackRightEdgePan, let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer {
            guard canTriggerRightEdgeDismiss else { return false }
            let vel = pan.velocity(in: view)
            let tr = pan.translation(in: view)
            let useVel = abs(vel.x) > 1 || abs(vel.y) > 1
            let dx = useVel ? vel.x : tr.x
            let dy = useVel ? vel.y : tr.y
            return dx < 0 && abs(dx) >= abs(dy) * 0.6
        }
        if gestureRecognizer === pullDownPan, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            guard let detail = activeDetailController,
                  !detail.isBlockingInteractionForMultiPageJumpGuide else { return false }
            let pointInDetail = detail.view.convert(pan.location(in: view), from: view)
            guard detail.isScrolledToTop(at: pointInDetail) else { return false }
            let vel = pan.velocity(in: view)
            let tr = pan.translation(in: view)
            let dy = abs(vel.y) > 1 ? vel.y : tr.y
            let dx = abs(vel.x) > 1 ? vel.x : tr.x
            return dy > 0 && abs(dy) > abs(dx)
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard otherGestureRecognizer !== gestureRecognizer else { return false }
        let isPageContentPan = otherGestureRecognizer is UIPanGestureRecognizer
            && !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
            && otherGestureRecognizer !== pullDownPan
            && (otherGestureRecognizer.view?.isDescendant(of: pageVC.view) == true)
        guard isPageContentPan else { return false }
        if gestureRecognizer === zoomEdgeGate {
            return canTriggerEdgeDismiss
        }
        if gestureRecognizer === fallbackRightEdgePan {
            return canTriggerRightEdgeDismiss
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === zoomEdgeGate {
            // Recognize simultaneously with UIKit's native `.zoom` dismiss recognizers on `self.view`
            // (which are NOT descendants of `pageVC.view`), while blocking descendant page scroll views.
            return otherGestureRecognizer.view?.isDescendant(of: pageVC.view) != true
        }
        return false
    }

    @objc private func handleFallbackDismissPan(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: view)
        let velocity = pan.velocity(in: view)
        let dy = max(0, translation.y)
        let progress = min(1, dy / max(240, view.bounds.height * 0.38))

        switch pan.state {
        case .began, .changed:
            let scale = 1.0 - progress * 0.14
            pageVC.view.transform = CGAffineTransform(translationX: translation.x * 0.35, y: dy)
                .scaledBy(x: scale, y: scale)
            pageVC.view.layer.cornerRadius = progress * 34
            pageVC.view.clipsToBounds = true
            view.backgroundColor = UIColor.pixapGroupedBackground.withAlphaComponent(max(0, 1 - progress * 1.15))

        case .ended, .cancelled, .failed:
            let shouldDismiss = pan.state == .ended && (dy > 110 || velocity.y > 750)
            if shouldDismiss {
                UIView.animate(springDuration: 0.28, bounce: 0.0) {
                    self.pageVC.view.alpha = 0
                    self.pageVC.view.transform = CGAffineTransform(translationX: translation.x * 0.4, y: self.view.bounds.height * 0.35)
                        .scaledBy(x: 0.82, y: 0.82)
                    self.view.backgroundColor = .clear
                } completion: { _ in
                    self.dismiss(animated: false)
                }
            } else {
                UIView.animate(springDuration: 0.32, bounce: 0.12) {
                    self.pageVC.view.transform = .identity
                    self.pageVC.view.layer.cornerRadius = 0
                    self.view.backgroundColor = .pixapGroupedBackground
                } completion: { _ in
                    self.pageVC.view.clipsToBounds = false
                }
            }
        default:
            break
        }
    }

    @objc private func handleFallbackRightEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
        let translation = pan.translation(in: view)
        let velocity = pan.velocity(in: view)
        let dx = min(0, translation.x)
        let absDx = abs(dx)
        let progress = min(1, absDx / max(200, view.bounds.width * 0.5))

        switch pan.state {
        case .began, .changed:
            let scale = 1.0 - progress * 0.08
            pageVC.view.transform = CGAffineTransform(translationX: dx, y: 0)
                .scaledBy(x: scale, y: scale)
            pageVC.view.layer.cornerRadius = progress * 28
            pageVC.view.clipsToBounds = true
            view.backgroundColor = UIColor.pixapGroupedBackground.withAlphaComponent(max(0, 1 - progress * 1.1))

        case .ended, .cancelled, .failed:
            let fast = velocity.x < -650
            let shouldDismiss = pan.state == .ended && (absDx > view.bounds.width * 0.28 || fast)
            if shouldDismiss {
                let targetX = -view.bounds.width
                UIView.animate(springDuration: 0.26, bounce: 0.0) {
                    self.pageVC.view.transform = CGAffineTransform(translationX: targetX, y: 0)
                    self.pageVC.view.alpha = 0.2
                    self.view.backgroundColor = .clear
                } completion: { _ in
                    self.dismiss(animated: false)
                }
            } else {
                UIView.animate(springDuration: 0.30, bounce: 0.12) {
                    self.pageVC.view.transform = .identity
                    self.pageVC.view.layer.cornerRadius = 0
                    self.view.backgroundColor = .pixapGroupedBackground
                } completion: { _ in
                    self.pageVC.view.clipsToBounds = false
                }
            }
        default:
            break
        }
    }

    /// Updates the backing feed list when the underlying feed loads more items.
    func updateItems(_ newItems: [ArtworkCardItem]) {
        guard !newItems.isEmpty else { return }
        let activeID = currentArtworkID
        let oldCount = items.count
        let oldPrevID = items.indices.contains(currentIndex - 1) ? items[currentIndex - 1].id : nil
        let oldNextID = items.indices.contains(currentIndex + 1) ? items[currentIndex + 1].id : nil

        items = newItems
        if let idx = newItems.firstIndex(where: { $0.id == activeID }) {
            currentIndex = idx
        } else {
            currentIndex = min(max(0, currentIndex), newItems.count - 1)
        }

        let newPrevID = items.indices.contains(currentIndex - 1) ? items[currentIndex - 1].id : nil
        let newNextID = items.indices.contains(currentIndex + 1) ? items[currentIndex + 1].id : nil
        let neighborsChanged = (oldPrevID != newPrevID)
            || (oldNextID != newNextID)
            || (oldCount <= 1 && items.count > 1)

        syncGestureSettings()
        #if targetEnvironment(macCatalyst)
        updateMacArtworkArrowVisibility()
        #endif
        if neighborsChanged {
            invalidatePageCacheIfIdle()
        }
        if let active = activeDetailController, active.isPrimaryMediaIdle {
            scheduleNeighborPrefetchIfIdle(for: active)
        }
    }

    // MARK: - Idle-Only Lightweight Neighbor Prefetch

    // 用户决策：详情页邻页预取严格让位于本页（尤其多图作品），仅在本页首屏/可见图片加载空闲后轻量预取 1 个邻页的首图预览，禁止过度预载。
    private func bindActiveDetailForNeighborPrefetch(_ detailVC: ArtworkDetailViewController?) {
        if observedDetailController !== detailVC {
            observedDetailController?.onPrimaryMediaIdle = nil
            observedDetailController?.onMultiPageJumpGuideVisibilityChanged = nil
            observedDetailController = detailVC
        }
        cancelNeighborPrefetch()
        syncPageScrollEnabled()
        guard let detailVC else { return }
        detailVC.onMultiPageJumpGuideVisibilityChanged = { [weak self] _ in
            self?.syncPageScrollEnabled()
        }
        detailVC.onPrimaryMediaIdle = { [weak self, weak detailVC] in
            guard let self, let detailVC else { return }
            self.scheduleNeighborPrefetchIfIdle(for: detailVC)
        }
        if detailVC.isPrimaryMediaIdle {
            scheduleNeighborPrefetchIfIdle(for: detailVC)
        }
    }

    private func cancelNeighborPrefetch() {
        neighborPrefetchDebounce?.cancel()
        neighborPrefetchDebounce = nil
        neighborPrefetchTask?.cancel()
        neighborPrefetchTask = nil
        if let token = neighborPrefetchImageToken {
            NativeArtworkImageLoader.shared.cancel(token)
            neighborPrefetchImageToken = nil
        }
    }

    private func preferredNeighborItem() -> ArtworkCardItem? {
        if items.indices.contains(currentIndex + 1) {
            return items[currentIndex + 1]
        }
        if items.indices.contains(currentIndex - 1) {
            return items[currentIndex - 1]
        }
        return nil
    }

    private func scheduleNeighborPrefetchIfIdle(for detailVC: ArtworkDetailViewController) {
        guard !isBeingDismissed,
              view.window != nil,
              detailVC === activeDetailController,
              detailVC.isPrimaryMediaIdle,
              let neighbor = preferredNeighborItem(),
              neighbor.id != prefetchedNeighborArtworkID else {
            return
        }

        cancelNeighborPrefetch()
        let expectedCurrentID = detailVC.artworkID
        let targetNeighbor = neighbor
        let work = DispatchWorkItem { [weak self, weak detailVC] in
            guard let self,
                  let detailVC,
                  !self.isBeingDismissed,
                  self.view.window != nil,
                  self.activeDetailController === detailVC,
                  detailVC.artworkID == expectedCurrentID,
                  detailVC.isPrimaryMediaIdle else {
                return
            }
            self.startNeighborPrefetch(for: targetNeighbor, expectedCurrentID: expectedCurrentID)
        }
        neighborPrefetchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func startNeighborPrefetch(for neighbor: ArtworkCardItem, expectedCurrentID: Int) {
        cancelNeighborPrefetch()
        let targetID = neighbor.id
        neighborPrefetchTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }

            let firstPagePath: String?
            let firstPageUrl: String?
            if let cached = await PixAPRuntime.shared.api.cachedIllust(id: targetID) {
                guard !Task.isCancelled else { return }
                let settings = PixAPRuntime.shared.settings
                let quality = cached.isManga ? settings.mangaQuality : settings.pictureQuality
                let urlStr = cached.detailURL(pageIndex: 0, quality: quality)
                let resolved = NativeCoreService.shared.resolveLocalOrRemote(urlStr)
                firstPagePath = resolved.path ?? neighbor.imagePath
                firstPageUrl = resolved.url ?? neighbor.imageUrl
            } else {
                // 用户决策：详情页邻页预取严禁写入浏览历史、严禁预载 Ugoira 动图整包，仅轻量获取首图元数据。
                let payload = await NativeCoreService.shared.fetchArtworkDetail(
                    id: targetID,
                    recordHistory: false,
                    includeUgoiraFrames: false
                )
                guard !Task.isCancelled else { return }
                firstPagePath = payload?.pages.first?.previewPath ?? neighbor.imagePath
                firstPageUrl = payload?.pages.first?.previewUrl ?? neighbor.imageUrl
            }

            guard !Task.isCancelled,
                  !self.isBeingDismissed,
                  self.view.window != nil,
                  let active = self.activeDetailController,
                  active.artworkID == expectedCurrentID,
                  active.isPrimaryMediaIdle else {
                return
            }

            self.prefetchedNeighborArtworkID = targetID
            // Strictly prefetch ONLY 1 first-page preview image at low priority (never preload multi-page neighbors)
            // with bounded downsampling so prefetch never exhausts RAM or decode slots.
            let prefetchMaxPx: CGFloat = 1440
            guard NativeArtworkImageLoader.shared.cachedImage(
                path: firstPagePath,
                url: firstPageUrl,
                blurred: false,
                maxPixelDimension: prefetchMaxPx
            ) == nil else {
                return
            }
            self.neighborPrefetchImageToken = NativeArtworkImageLoader.shared.loadImage(
                path: firstPagePath,
                url: firstPageUrl,
                blurred: false,
                priority: false,
                maxPixelDimension: prefetchMaxPx
            ) { [weak self] _ in
                self?.neighborPrefetchImageToken = nil
            }
        }
    }

    private func makeDetailController(at index: Int) -> ArtworkDetailViewController? {
        guard items.indices.contains(index) else { return nil }
        let detail = ArtworkDetailViewController(
            card: items[index],
            nsfwMode: nsfwMode,
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
            },
            onDismissToHome: { [weak self] in
                let root = self?.view.window?.rootViewController ?? self?.presentingViewController
                root?.dismiss(animated: true)
            },
            onOpenRelated: { [weak self] relatedItems, selectedIndex, relatedZoomSource, onPresented in
                self?.presentRelated(
                    relatedItems: relatedItems,
                    initialIndex: selectedIndex,
                    zoomSource: relatedZoomSource,
                    onPresented: onPresented
                )
            },
            onBookmarkChanged: { [weak self] id, bookmarked in
                guard let self else { return }
                for idx in self.items.indices where self.items[idx].id == id {
                    self.items[idx] = self.items[idx].withBookmarked(bookmarked)
                }
                self.onBookmarkChanged?(id, bookmarked)
            }
        )
        detail.onMultiPageJumpGuideVisibilityChanged = { [weak self] _ in
            self?.syncPageScrollEnabled()
        }
        if index == currentIndex && pendingInitialMangaPageIndex > 0 {
            detail.initialMangaPageIndex = pendingInitialMangaPageIndex
            pendingInitialMangaPageIndex = 0
        }
        return detail
    }

    private func presentRelated(
        relatedItems: [ArtworkCardItem],
        initialIndex: Int,
        zoomSource: ArtworkZoomSourceProviding?,
        onPresented: (ArtworkPagerViewController) -> Void
    ) {
        let pager = ArtworkPagerViewController(
            items: relatedItems,
            initialIndex: initialIndex,
            nsfwMode: nsfwMode,
            zoomSource: zoomSource
        )
        pager.modalPresentationStyle = .fullScreen
        let options = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak zoomSource, weak pager, weak self] _ in
            guard let zoomSource, let pager else { return nil }
            let expectedWin = self?.view.window ?? pager.presentingViewController?.view.window
            return PixAPZoomTransitionValidator.validSourceView(
                zoomSource.sourceImageView(forArtworkID: pager.currentArtworkID),
                in: expectedWin
            )
        }
        onPresented(pager)
        present(pager, animated: true)
    }

    // MARK: - UIPageViewControllerDataSource & Delegate

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerBefore viewController: UIViewController
    ) -> UIViewController? {
        guard PixAPRuntime.shared.settings.swipeChangeArtwork,
              activeDetailController?.isBlockingInteractionForMultiPageJumpGuide != true else { return nil }
        guard let detail = viewController as? ArtworkDetailViewController,
              let idx = items.firstIndex(where: { $0.id == detail.artworkID }) else {
            return nil
        }
        return makeDetailController(at: idx - 1)
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerAfter viewController: UIViewController
    ) -> UIViewController? {
        guard PixAPRuntime.shared.settings.swipeChangeArtwork,
              activeDetailController?.isBlockingInteractionForMultiPageJumpGuide != true else { return nil }
        guard let detail = viewController as? ArtworkDetailViewController,
              let idx = items.firstIndex(where: { $0.id == detail.artworkID }) else {
            return nil
        }
        requestMoreArtworksIfNearTail(index: idx)
        return makeDetailController(at: idx + 1)
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        willTransitionTo pendingViewControllers: [UIViewController]
    ) {
        // Immediately abort any in-flight neighbor prefetch the instant the user starts swiping.
        cancelNeighborPrefetch()
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        guard completed,
              let detail = pageViewController.viewControllers?.first as? ArtworkDetailViewController,
              let idx = items.firstIndex(where: { $0.id == detail.artworkID }) else {
            flushPendingPageCacheInvalidationIfNeeded()
            if let active = activeDetailController, active.isPrimaryMediaIdle {
                scheduleNeighborPrefetchIfIdle(for: active)
            }
            return
        }
        currentIndex = idx
        prefetchedNeighborArtworkID = nil
        bindActiveDetailForNeighborPrefetch(detail)
        #if targetEnvironment(macCatalyst)
        updateMacArtworkArrowVisibility()
        #endif
        flushPendingPageCacheInvalidationIfNeeded()
        requestMoreArtworksIfNearTail(index: idx)
    }
}
