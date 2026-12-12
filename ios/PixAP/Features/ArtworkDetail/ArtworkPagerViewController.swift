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
        activeDetailController?.isShowingMultiPageJumpGuide != true
    }

    private var items: [ArtworkCardItem]
    private var currentIndex: Int
    private let nsfwMode: String
    private weak var zoomSource: ArtworkZoomSourceProviding?

    private let pageVC: UIPageViewController
    private var pullDownPan: UIPanGestureRecognizer?
    private var leftEdgePan: UIScreenEdgePanGestureRecognizer?
    private var rightEdgePan: UIScreenEdgePanGestureRecognizer?
    private var settingsObserver: NSObjectProtocol?
    var zoomAnchorCleanup: (() -> Void)?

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

    // 用户决策：多图详情页「下翻直达简介」聚光引导显示期间，阻止 `.zoom` 交互下拉/边缘手势直接关闭页面绕过引导；
    // 同时必须遵守 UIKit 默认的 `context.willBegin`，仅放行明确的左边缘右滑返回，其余一切方向（含斜拖、慢拖）
    // 均严格校验触摸点所在滚动视图位于顶部，禁止页面未在顶部时下滑直接关闭。
    func makeZoomOptions() -> UIViewController.Transition.ZoomOptions {
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { [weak self] context in
            guard context.willBegin else { return false }
            guard let self, let detail = self.activeDetailController else { return true }
            if detail.isShowingMultiPageJumpGuide {
                return false
            }
            let isLeftEdgeSwipeBack = context.location.x <= 44
                && context.velocity.dx > 0
                && abs(context.velocity.dx) > abs(context.velocity.dy)
            if isLeftEdgeSwipeBack {
                return true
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
        zoomSource: ArtworkZoomSourceProviding?
    ) {
        self.items = items
        self.currentIndex = min(max(0, initialIndex), max(0, items.count - 1))
        self.nsfwMode = nsfwMode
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

        // Always install screen-edge interactive dismiss gestures:
        // - Right-edge dismiss (governed by `artworkRightEdgeBack`).
        // - Left-edge dismiss: when opened without `.zoom`, delegate to the shared parallax
        //   `enableModalEdgeSwipeBack()` transition so dismissing reveals the live underlying screen
        //   rather than a black window backdrop; when opened with `.zoom`, install `leftEdgePan`
        //   for `swipeChangeArtwork && currentIndex > 0` where `UIPageViewController` would
        //   otherwise consume a left-edge back swipe into previous-artwork paging.
        installRightEdgeDismissGesture()
        if preferredTransition == nil {
            enableModalEdgeSwipeBack()
            installFallbackPullDownDismissGesture()
        } else {
            installLeftEdgeDismissGesture()
        }

        syncGestureSettings()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.syncGestureSettings()
        }
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        if let active = activeDetailController, active.isPrimaryMediaIdle {
            scheduleNeighborPrefetchIfIdle(for: active)
        }
    }

    @objc func previousArtworkCommand() {
        guard activeDetailController?.isShowingMultiPageJumpGuide != true else { return }
        let target = currentIndex - 1
        guard items.indices.contains(target), let vc = makeDetailController(at: target) else { return }
        cancelNeighborPrefetch()
        prefetchedNeighborArtworkID = nil
        currentIndex = target
        pageVC.setViewControllers([vc], direction: .reverse, animated: !UIAccessibility.isReduceMotionEnabled)
        bindActiveDetailForNeighborPrefetch(vc)
    }

    @objc func nextArtworkCommand() {
        guard activeDetailController?.isShowingMultiPageJumpGuide != true else { return }
        let target = currentIndex + 1
        guard items.indices.contains(target), let vc = makeDetailController(at: target) else { return }
        cancelNeighborPrefetch()
        prefetchedNeighborArtworkID = nil
        currentIndex = target
        pageVC.setViewControllers([vc], direction: .forward, animated: !UIAccessibility.isReduceMotionEnabled)
        bindActiveDetailForNeighborPrefetch(vc)
        if target >= items.count - 3 {
            zoomSource?.requestMoreArtworksForPager()
        }
    }

    @objc func saveActiveArtworkCommand() {
        activeDetailController?.triggerSaveFromKeyboard()
    }

    @objc func toggleBookmarkActiveArtworkCommand() {
        activeDetailController?.triggerToggleBookmarkFromKeyboard()
    }

    @objc func dismissPagerCommand() {
        guard activeDetailController?.isShowingMultiPageJumpGuide != true else { return }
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
        let settings = PixAPRuntime.shared.settings
        let swipeEnabled = settings.swipeChangeArtwork
            && items.count > 1
            && (activeDetailController?.isShowingMultiPageJumpGuide != true)
        for subview in pageVC.view.subviews {
            if let sv = subview as? UIScrollView {
                sv.isScrollEnabled = swipeEnabled
                // Prevent `_UIQueuingScrollView` from rubber-banding past page 0 and stealing
                // `.zoom`'s native left-edge swipe-back when at the first artwork.
                sv.bounces = false
            }
        }
    }

    private func syncGestureSettings() {
        syncPageScrollEnabled()
        rightEdgePan?.isEnabled = PixAPRuntime.shared.settings.artworkRightEdgeBack
    }

    private func installRightEdgeDismissGesture() {
        let rightEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleFallbackEdgePan(_:)))
        rightEdge.edges = .right
        rightEdge.delegate = self
        rightEdge.isEnabled = PixAPRuntime.shared.settings.artworkRightEdgeBack
        view.addGestureRecognizer(rightEdge)
        rightEdgePan = rightEdge
    }

    private func installLeftEdgeDismissGesture() {
        let leftEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleFallbackEdgePan(_:)))
        leftEdge.edges = .left
        leftEdge.delegate = self
        view.addGestureRecognizer(leftEdge)
        leftEdgePan = leftEdge
    }

    private func installFallbackPullDownDismissGesture() {
        let downPan = UIPanGestureRecognizer(target: self, action: #selector(handleFallbackDismissPan(_:)))
        downPan.delegate = self
        view.addGestureRecognizer(downPan)
        pullDownPan = downPan
    }

    private func shouldActivateLeftEdgeDismiss() -> Bool {
        guard preferredTransition != nil,
              presentedViewController == nil,
              transitionCoordinator == nil,
              activeDetailController?.isShowingMultiPageJumpGuide != true else { return false }
        return PixAPRuntime.shared.settings.swipeChangeArtwork && items.count > 1 && currentIndex > 0
    }

    private func shouldActivateRightEdgeDismiss() -> Bool {
        PixAPRuntime.shared.settings.artworkRightEdgeBack
            && presentedViewController == nil
            && transitionCoordinator == nil
            && activeDetailController?.isShowingMultiPageJumpGuide != true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === rightEdgePan, let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer {
            guard shouldActivateRightEdgeDismiss() else { return false }
            let vel = pan.velocity(in: view)
            let tr = pan.translation(in: view)
            let useVel = abs(vel.x) > 1 || abs(vel.y) > 1
            let dx = useVel ? vel.x : tr.x
            let dy = useVel ? vel.y : tr.y
            return dx < 0 && abs(dx) >= abs(dy) * 0.8
        }
        if gestureRecognizer === leftEdgePan, let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer {
            guard shouldActivateLeftEdgeDismiss() else { return false }
            let vel = pan.velocity(in: view)
            let tr = pan.translation(in: view)
            let useVel = abs(vel.x) > 1 || abs(vel.y) > 1
            let dx = useVel ? vel.x : tr.x
            let dy = useVel ? vel.y : tr.y
            return dx > 0 && dx >= abs(dy) * 0.8
        }
        if gestureRecognizer === pullDownPan, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            guard let detail = activeDetailController,
                  !detail.isShowingMultiPageJumpGuide else { return false }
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
        if gestureRecognizer === rightEdgePan {
            guard shouldActivateRightEdgeDismiss() else { return false }
            return otherGestureRecognizer is UIPanGestureRecognizer
                && !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
                && otherGestureRecognizer !== pullDownPan
        }
        if gestureRecognizer === leftEdgePan {
            guard shouldActivateLeftEdgeDismiss() else { return false }
            return otherGestureRecognizer is UIPanGestureRecognizer
                && !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
                && otherGestureRecognizer !== pullDownPan
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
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

    @objc private func handleFallbackEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
        let isLeft = pan.edges == .left
        let translation = pan.translation(in: view)
        let velocity = pan.velocity(in: view)
        let dx = isLeft ? max(0, translation.x) : min(0, translation.x)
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
            let fast = isLeft ? velocity.x > 650 : velocity.x < -650
            let shouldDismiss = pan.state == .ended && (absDx > view.bounds.width * 0.28 || fast)
            if shouldDismiss {
                let targetX = isLeft ? view.bounds.width : -view.bounds.width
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
        items = newItems
        if let idx = newItems.firstIndex(where: { $0.id == activeID }) {
            currentIndex = idx
        }
        syncGestureSettings()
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
            onOpenRelated: { [weak self] relatedItems, selectedIndex, sourceProvider in
                self?.presentRelated(relatedItems: relatedItems, initialIndex: selectedIndex, sourceProvider: sourceProvider)
            },
            onBookmarkChanged: { [weak self] id, bookmarked in
                guard let self, let idx = self.items.firstIndex(where: { $0.id == id }) else { return }
                self.items[idx] = self.items[idx].withBookmarked(bookmarked)
            }
        )
        detail.onMultiPageJumpGuideVisibilityChanged = { [weak self] _ in
            self?.syncPageScrollEnabled()
        }
        return detail
    }

    private func presentRelated(
        relatedItems: [ArtworkCardItem],
        initialIndex: Int,
        sourceProvider: @escaping (Int) -> UIView?
    ) {
        let pager = ArtworkPagerViewController(
            items: relatedItems,
            initialIndex: initialIndex,
            nsfwMode: nsfwMode,
            zoomSource: nil
        )
        pager.modalPresentationStyle = .fullScreen
        let options = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak pager] _ in
            guard let pager else { return nil }
            return sourceProvider(pager.currentArtworkID)
        }
        present(pager, animated: true)
    }

    // MARK: - UIPageViewControllerDataSource & Delegate

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerBefore viewController: UIViewController
    ) -> UIViewController? {
        guard PixAPRuntime.shared.settings.swipeChangeArtwork,
              activeDetailController?.isShowingMultiPageJumpGuide != true else { return nil }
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
              activeDetailController?.isShowingMultiPageJumpGuide != true else { return nil }
        guard let detail = viewController as? ArtworkDetailViewController,
              let idx = items.firstIndex(where: { $0.id == detail.artworkID }) else {
            return nil
        }
        if idx >= items.count - 3 {
            zoomSource?.requestMoreArtworksForPager()
        }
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
            if let active = activeDetailController, active.isPrimaryMediaIdle {
                scheduleNeighborPrefetchIfIdle(for: active)
            }
            return
        }
        currentIndex = idx
        prefetchedNeighborArtworkID = nil
        bindActiveDetailForNeighborPrefetch(detail)
        if idx >= items.count - 3 {
            zoomSource?.requestMoreArtworksForPager()
        }
    }
}
