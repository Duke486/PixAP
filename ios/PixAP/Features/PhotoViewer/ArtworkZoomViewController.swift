import CoreText
import ImageIO
import PixAPCore
import UIKit
import Vision

/// iOS Photos-grade full-screen artwork zoom viewer.
///
/// - Pure black canvas with `UIPageViewController` + `UIScrollView` pinch/double-tap zoom.
/// - Top bar: circular Liquid Glass close button, center glass capsule page indicator,
///   and right `HD` original toggle glass capsule.
/// - Bottom bar: centered translucent Liquid Glass action capsule (Save, Bookmark, Share),
///   never backed by an opaque black bar.
/// - Single tap toggles chrome & status bar smoothly (`0.22s`).
/// - Presented via native `UIViewController.Transition.zoom`; the caller pins
///   `sourceViewProvider` to the originally tapped image view so swiping pages
///   still returns cleanly to the image that opened the viewer.
final class ArtworkZoomViewController: UIViewController,
    UIPageViewControllerDataSource,
    UIPageViewControllerDelegate,
    UIGestureRecognizerDelegate,
    PixAPEdgeSwipeBackControlling {

    // 用户决策：大图查看器多图常规模式支持屏幕左边缘右滑返回（画面中间右滑仍翻上一页）；
    // 漫画向右翻页模式未到末页时保持正常翻页；放大态画面中间保持拖动看图与到边翻页，但明确从屏幕边缘滑动可返回。
    var allowsEdgeSwipeBack: Bool {
        if isBlockingInteractionForComicTranslationGuide {
            return false
        }
        if isMangaRTL && pages.count > 1 && currentIndex < pages.count - 1 {
            return false
        }
        return !ugoiraIsScrubbing
    }

    struct Callbacks {
        let onSavePage: (_ pageIndex: Int) -> Void
        let onToggleBookmark: () -> Bool
        let onPrivateBookmark: (() -> Void)?
        let onSharePage: (_ pageIndex: Int, _ sourceView: UIView) -> Void
        let onCopyPage: ((_ pageIndex: Int) -> Void)?
        let onReverseSearchPage: ((_ pageIndex: Int, _ image: UIImage) -> Void)?

        init(
            onSavePage: @escaping (_ pageIndex: Int) -> Void,
            onToggleBookmark: @escaping () -> Bool,
            onPrivateBookmark: (() -> Void)? = nil,
            onSharePage: @escaping (_ pageIndex: Int, _ sourceView: UIView) -> Void,
            onCopyPage: ((_ pageIndex: Int) -> Void)? = nil,
            onReverseSearchPage: ((_ pageIndex: Int, _ image: UIImage) -> Void)? = nil
        ) {
            self.onSavePage = onSavePage
            self.onToggleBookmark = onToggleBookmark
            self.onPrivateBookmark = onPrivateBookmark
            self.onSharePage = onSharePage
            self.onCopyPage = onCopyPage
            self.onReverseSearchPage = onReverseSearchPage
        }
    }

    let pages: [ArtworkDetailPayload.PageImage]
    var currentIndex: Int
    /// Exposes the currently viewed page index so `.zoom` dismissal can return directly
    /// to the page the user swiped to inside the full-screen viewer.
    var currentPageIndex: Int { currentIndex }
    /// Exposes the image currently rendered on screen for seamless frame-0 `.zoom` return.
    var currentDisplayedImage: UIImage? { currentPageController?.currentDisplayedImage }
    /// Fired whenever the user swipes or uses arrow keys to switch pages inside the viewer.
    var onCurrentPageChanged: ((Int) -> Void)?
    /// Resolves the live presenting source view for the current page so interactive edge zoom-back
    /// morphs cleanly into the active page on the underlying screen.
    var zoomSourceViewProvider: (() -> UIView?)?

    private var preferOriginal: Bool
    private let hideHDToggle: Bool
    private var isBookmarked: Bool
    private let artworkID: Int
    let isUgoira: Bool
    private let isManga: Bool
    private let translationContext: TranslationContext
    let callbacks: Callbacks

    let pageVC: UIPageViewController
    private var pullDownPan: UIPanGestureRecognizer?
    private var zoomEdgeGate: PixAPZoomEdgeHotZoneGateGesture?
    private let zoomEdgeDismissDriver = PixAPZoomEdgeDismissDriver()
    private weak var initialZoomSourceView: UIView?
    private var fallbackRightEdgePan: UIScreenEdgePanGestureRecognizer?
    private var settingsObserver: NSObjectProtocol?
    private var translationObserver: NSObjectProtocol?
    let topBar = UIView()
    let closeButton = UIButton(type: .system)
    private let pagePill = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let pageLabel = UILabel()
    private let hdButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)

    enum CachedPageTranslation {
        case translated(blocks: [ComicRenderedBlock], targetLanguage: AppLanguagePolicy)
        case noText(targetLanguage: AppLanguagePolicy, fromPrefetch: Bool)

        var targetLanguage: AppLanguagePolicy {
            switch self {
            case .translated(_, let lang), .noText(let lang, _):
                return lang
            }
        }
    }

    private enum PageTranslationOutcome {
        case translated([ComicRenderedBlock], AppLanguagePolicy)
        case noText(AppLanguagePolicy)
        case failed(error: Error?, isFatal: Bool)
        case cancelled
    }

    private struct InFlightPageTranslationEntry {
        let id: UUID
        let targetLanguage: AppLanguagePolicy
        let task: Task<PageTranslationOutcome, Never>
    }

    // VLM comic/image translation state (static images only; hidden on Ugoira)
    var isOCROverlayActive = false
    private var isAutoTranslateSessionActive = false
    private var ocrTask: Task<Void, Never>?
    private var ocrPrefetchTask: Task<Void, Never>?
    private var inFlightPageTranslationTasks: [Int: InFlightPageTranslationEntry] = [:]
    var pageTranslationCache: [Int: CachedPageTranslation] = [:]
    private var pageTranslationCacheEpoch: UInt64 = 0
    private var ocrGeneration: UInt64 = 0

    // 用户决策：大图查看器首次成功翻译某页且存在有效面积译文覆盖原图时，淡入全屏暗化聚光引导仅高亮屏幕上面积最大的译文区域；
    // 预锁定与展示期间阻止缩放、翻页与关闭手势防跳过，点击「我知道了」或直接点按高亮译文后永久关闭。
    var comicTranslationGuideView: ComicTranslationCoachMarkView?
    weak var comicTranslationGuideBubble: ComicTypesetBubbleView?
    var isComicTranslationGuidePreLocked = false
    var comicTranslationGuidePresentWorkItem: DispatchWorkItem?
    var comicTranslationGuideSafetyUnlockWorkItem: DispatchWorkItem?
    var pendingComicTranslationGuideAfterGesture = false
    var pendingComicTranslationGuideAfterModal = false
    var pendingComicTranslationGuideAfterImageLoad = false

    var isBlockingInteractionForComicTranslationGuide: Bool {
        comicTranslationGuideView != nil || isComicTranslationGuidePreLocked
    }

    // 用户决策：默认关闭「大图查看漫画时向右翻页」开关；开启后查看多页漫画大图采用右滑进入下一页，且每次打开漫画大图均显示「漫画右滑翻页」轻量提示。
    private let mangaTipPill = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let mangaTipLabel = UILabel()
    private var mangaTipDismissWorkItem: DispatchWorkItem?
    private var didShowMangaTip = false
    private var lastAppliedMangaRTL = false

    // 用户决策：全屏大图直接自动播放 Ugoira 动图并配备液态玻璃风格帧进度条，不做倍速控制。
    private let ugoiraBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let ugoiraPlayPauseButton = UIButton(type: .system)
    private let ugoiraSlider = UISlider()
    private let ugoiraFrameLabel = UILabel()
    private var initialUgoiraFrames: [ArtworkDetailPayload.UgoiraFrame]
    private var initialUgoiraImages: [UIImage]
    private var initialUgoiraDelays: [TimeInterval]
    private var initialUgoiraImage: UIImage?
    private var ugoiraPlayer: UgoiraFramePlayer?
    private var ugoiraCurrentFrameIndex = 0
    private var ugoiraTotalFrameCount = 0
    private var ugoiraIsPlaying = true
    private var ugoiraIsScrubbing = false
    private var ugoiraWasPlayingBeforeScrub = false
    private var ugoiraLoadFailed = false
    private var ugoiraLoadTask: Task<Void, Never>?
    private var ugoiraLoadGeneration: UInt64 = 0
    var isViewCurrentlyVisible = false
    private var lifecycleObservers: [NSObjectProtocol] = []

    let bottomBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let bottomStack = UIStackView()
    private let saveButton = UIButton(type: .system)
    let bookmarkButton = UIButton(type: .system)
    private let translateButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    #if targetEnvironment(macCatalyst)
    let macDesktopState = MacZoomDesktopState()
    #endif

    var chromeVisible = true
    override var prefersStatusBarHidden: Bool { !chromeVisible }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    var isMangaRTL: Bool {
        // 用户决策：默认关闭「大图查看漫画时向右翻页」开关；开启后查看多页漫画大图采用右滑进入下一页，且每次打开漫画大图均显示「漫画右滑翻页」轻量提示。
        isManga && pages.count > 1 && PixAPRuntime.shared.settings.mangaZoomRTL
    }

    private var isImageTranslationAvailable: Bool {
        // 用户决策：翻译设置未开启「翻译图片」实验性开关时，不展示大图查看器中的图片翻译入口。
        !isUgoira && TranslationService.shared.isImageTranslationEnabled
    }

    var currentPageController: ZoomableImagePageController? {
        pageVC.viewControllers?.first as? ZoomableImagePageController
    }

    var pageScrollView: UIScrollView? {
        pageVC.view.subviews.first(where: { $0 is UIScrollView }) as? UIScrollView
    }

    func syncPageScrollEnabledForCurrentZoom() {
        guard let pageScroll = pageScrollView else { return }
        let desired = !isBlockingInteractionForComicTranslationGuide
            && pages.count > 1
            && (currentPageController?.canTurnPageHorizontally ?? true)
        if pageScroll.isScrollEnabled == desired { return }
        if !desired && !isBlockingInteractionForComicTranslationGuide && (pageScroll.isTracking || pageScroll.isDragging || pageScroll.isDecelerating) {
            return
        }
        pageScroll.isScrollEnabled = desired
    }

    // 用户决策：大图查看器 `.zoom` 交互关闭区分边缘热区与中间画布：
    // - 左边缘 48pt 向右滑（漫画右滑翻页未到末页除外）与右边缘 48pt 向左滑（开启右侧返回时）即使在多图第 2~N 页或放大查看态
    //   也保留预见性底层透视与一镜到底回弹；
    // - 画面中间区域保持放大拖动看图 / 多图左右翻页，并在最小缩放态支持下拉关闭，且避开顶/底栏与 Ugoira 控制条。
    func makeZoomOptions() -> UIViewController.Transition.ZoomOptions {
        initialZoomSourceView = zoomSourceViewProvider?()
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { [weak self] context in
            guard let self else { return context.willBegin }
            if self.isBlockingInteractionForComicTranslationGuide {
                return false
            }
            guard !self.isChromeRegionBlocked(at: context.location) else { return false }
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
            if self.canTriggerLeftEdgeDismiss
                && isNativeLeftEdge
                && ((dx > 0 && dx >= absDy * 0.6) || (context.willBegin && dx >= 0 && absDy < 1)) {
                return true
            }
            if self.zoomEdgeGate?.activeEdge == .left {
                return false
            }

            guard context.willBegin else { return false }
            guard let currentPage = self.currentPageController, currentPage.isAtMinimumZoom else {
                return false
            }
            if self.pages.count > 1 && absDx > absDy {
                return false
            }
            return true
        }
        return options
    }

    private func isChromeRegionBlocked(at locationInView: CGPoint) -> Bool {
        guard isViewLoaded else { return false }
        if topBar.alpha > 0.05 && topBar.frame.insetBy(dx: -8, dy: -8).contains(locationInView) {
            return true
        }
        if bottomBar.alpha > 0.05 && bottomBar.frame.insetBy(dx: -8, dy: -8).contains(locationInView) {
            return true
        }
        if !ugoiraBar.isHidden && ugoiraBar.alpha > 0.05 && ugoiraBar.frame.insetBy(dx: -12, dy: -12).contains(locationInView) {
            return true
        }
        if ugoiraIsScrubbing {
            return true
        }
        #if targetEnvironment(macCatalyst)
        if macDesktopState.isScrubbingZoomSlider {
            return true
        }
        #endif
        return false
    }

    private func isInteractiveDismissBlocked(at locationInView: CGPoint) -> Bool {
        if isBlockingInteractionForComicTranslationGuide {
            return true
        }
        if isChromeRegionBlocked(at: locationInView) {
            return true
        }
        guard let currentPage = currentPageController, currentPage.isAtMinimumZoom else {
            return true
        }
        return false
    }

    init(
        pages: [ArtworkDetailPayload.PageImage],
        initialIndex: Int,
        isBookmarked: Bool,
        preferOriginal: Bool = false,
        hideHDToggle: Bool = false,
        artworkID: Int = 0,
        isUgoira: Bool = false,
        isManga: Bool = false,
        translationContext: TranslationContext = .none,
        initialUgoiraImages: [UIImage] = [],
        initialUgoiraDelays: [TimeInterval] = [],
        initialUgoiraFrames: [ArtworkDetailPayload.UgoiraFrame] = [],
        initialUgoiraImage: UIImage? = nil,
        callbacks: Callbacks
    ) {
        self.pages = pages
        self.currentIndex = min(max(0, initialIndex), max(0, pages.count - 1))
        self.isBookmarked = isBookmarked
        self.isUgoira = isUgoira
        self.isManga = isManga
        self.translationContext = translationContext
        self.artworkID = artworkID
        self.hideHDToggle = hideHDToggle || isUgoira
        self.preferOriginal = isUgoira ? false : (preferOriginal || hideHDToggle)
        self.initialUgoiraFrames = initialUgoiraFrames
        self.initialUgoiraImages = initialUgoiraImages
        self.initialUgoiraDelays = initialUgoiraDelays
        self.initialUgoiraImage = initialUgoiraImage ?? initialUgoiraImages.first
        self.callbacks = callbacks
        self.pageVC = UIPageViewController(
            transitionStyle: .scroll,
            navigationOrientation: .horizontal,
            options: [.interPageSpacing: 20]
        )
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        comicTranslationGuidePresentWorkItem?.cancel()
        comicTranslationGuideSafetyUnlockWorkItem?.cancel()
        ocrTask?.cancel()
        ocrPrefetchTask?.cancel()
        inFlightPageTranslationTasks.values.forEach { $0.task.cancel() }
        releaseUgoiraResources()
        mangaTipDismissWorkItem?.cancel()
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = translationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func releaseUgoiraResources() {
        ugoiraLoadGeneration &+= 1
        ugoiraLoadTask?.cancel()
        ugoiraLoadTask = nil
        ugoiraPlayer?.stopAndRelease()
        ugoiraPlayer = nil
        initialUgoiraFrames.removeAll(keepingCapacity: false)
        initialUgoiraImages.removeAll(keepingCapacity: false)
        initialUgoiraDelays.removeAll(keepingCapacity: false)
        initialUgoiraImage = nil
        ugoiraTotalFrameCount = 0
        ugoiraCurrentFrameIndex = 0
    }

    func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        lastAppliedMangaRTL = isMangaRTL

        addChild(pageVC)
        pageVC.view.backgroundColor = .black
        pageVC.view.frame = view.bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageVC.dataSource = self
        pageVC.delegate = self
        view.addSubview(pageVC.view)
        pageVC.didMove(toParent: self)

        if let initial = makePageController(at: currentIndex) {
            pageVC.setViewControllers([initial], direction: .forward, animated: false)
            syncPageScrollEnabledForCurrentZoom()
        }

        buildTopBar()
        #if targetEnvironment(macCatalyst)
        buildMacDesktopControls()
        #endif
        buildMangaTipPill()
        buildBottomBar()
        buildUgoiraScrubberBar()
        // When opened without UIKit `.zoom` transition, use the shared parallax edge-swipe dismiss,
        // fallback pull-down, and optional right-edge dismiss; when opened with `.zoom`, install ONLY
        // the passive `PixAPZoomEdgeHotZoneGateGesture` so left/right edge hot zones yield inner scroll
        // views directly to UIKit's native `.zoom` interactive dismiss (even on page 2..N or while zoomed in)
        // with full predictive live backdrop and 一镜到底 zoom-back.
        if preferredTransition == nil {
            enableModalEdgeSwipeBack()
            installPullDownDismissGesture()
            installFallbackRightEdgeDismissGesture()
        } else {
            installZoomEdgeHotZoneGate()
        }
        updatePageIndicator()
        updateHDAppearance()
        updateBookmarkAppearance()

        if isUgoira {
            configureInitialUgoiraPlayback()
        }

        registerLifecycleObservers()

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.fallbackRightEdgePan?.isEnabled = PixAPRuntime.shared.settings.artworkRightEdgeBack
            self.rebuildTopMoreMenu()
            self.rebuildShareMenu()
            let nextRTL = self.isMangaRTL
            if nextRTL != self.lastAppliedMangaRTL {
                self.lastAppliedMangaRTL = nextRTL
                if let current = self.currentPageController {
                    self.pageVC.setViewControllers([current], direction: .forward, animated: false)
                    self.syncPageScrollEnabledForCurrentZoom()
                }
            }
        }

        translationObserver = NotificationCenter.default.addObserver(
            forName: .pixapTranslationStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.isImageTranslationAvailable {
                    self.pageTranslationCache.removeAll()
                    if self.isOCROverlayActive || self.ocrTask != nil || self.isAutoTranslateSessionActive {
                        self.clearOCROverlay(endAutoSession: true)
                    } else {
                        self.updateTranslateButtonAppearance()
                    }
                    return
                }
                let targetLang = self.currentTranslationTargetLanguage
                if self.pageTranslationCache.values.contains(where: { $0.targetLanguage != targetLang }) {
                    self.pageTranslationCache.removeAll()
                }
                for (idx, entry) in self.inFlightPageTranslationTasks where entry.targetLanguage != targetLang {
                    entry.task.cancel()
                    self.inFlightPageTranslationTasks.removeValue(forKey: idx)
                }
                if !TranslationSettingsStore.shared.autoTranslateImagesOnSwipe {
                    self.isAutoTranslateSessionActive = false
                    self.cancelPrefetchAndOutOfWindowTasks(keepCurrentPage: true)
                } else if self.isAutoTranslateSessionActive && self.isOCROverlayActive && self.ocrTask == nil {
                    self.schedulePrefetchUpcomingPages()
                }
                self.updateTranslateButtonAppearance()
            }
        }

        lifecycleObservers.append(
            NotificationCenter.default.addObserver(
                forName: .pixapTranslationCacheDidClear,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pageTranslationCacheEpoch &+= 1
                    self.pageTranslationCache.removeAll()
                    self.cancelPrefetchAndOutOfWindowTasks(keepCurrentPage: self.isOCROverlayActive)
                }
            }
        )
    }

    private func installPullDownDismissGesture() {
        let downPan = UIPanGestureRecognizer(target: self, action: #selector(handlePullDownPan(_:)))
        downPan.maximumNumberOfTouches = 1
        downPan.delegate = self
        view.addGestureRecognizer(downPan)
        pullDownPan = downPan
    }

    private func installZoomEdgeHotZoneGate() {
        let gate = PixAPZoomEdgeHotZoneGateGesture(target: self, action: #selector(handleZoomEdgeHotZoneGate(_:)))
        gate.delegate = self
        gate.isLeftEdgeEnabled = { [weak self] in
            self?.canTriggerLeftEdgeDismiss == true
        }
        gate.isRightEdgeEnabled = { [weak self] in
            self?.canTriggerRightEdgeDismiss == true
        }
        gate.isLocationBlocked = { [weak self] loc in
            self?.isChromeRegionBlocked(at: loc) ?? false
        }
        gate.dynamicHotZoneWidth = { [weak self] in
            // While zoomed in, tighten edge-back capture to 24pt so panning near the sides of a
            // zoomed artwork never accidentally pulls the screen edge instead of moving the image.
            let isZoomed = self?.currentPageController?.isAtMinimumZoom == false
            return isZoomed ? 24 : PixAPZoomEdgeHotZoneGateGesture.hotZoneWidth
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

    // 用户决策：
    // - 常规多图第 1~N 页及放大态：左边缘 44pt 向右滑与右边缘 44pt 向左滑（开启右侧返回时）均直通原生 `.zoom` 预见性返回；
    // - 漫画向右翻页模式未到末页：保持左边缘正常向右翻下一页；
    // - 画面中间安全区保持放大拖动看图及到边继续翻页，互不干扰。
    private var canTriggerLeftEdgeDismiss: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        // Allow interrupting non-interactive `.zoom` presentation spring tails so edge-back works
        // immediately after opening without waiting ~0.8s for the spring tail to finish.
        guard !isBlockingInteractionForComicTranslationGuide,
              presentedViewController == nil,
              !isBeingDismissed,
              !zoomEdgeDismissDriver.isTransitioning,
              !(transitionCoordinator?.isInteractive == true),
              !ugoiraIsScrubbing else {
            return false
        }
        if isMangaRTL && pages.count > 1 && currentIndex < pages.count - 1 {
            return false
        }
        return true
        #endif
    }

    private var canTriggerRightEdgeDismiss: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        PixAPRuntime.shared.settings.artworkRightEdgeBack
            && !isBlockingInteractionForComicTranslationGuide
            && presentedViewController == nil
            && !isBeingDismissed
            && !zoomEdgeDismissDriver.isTransitioning
            && !(transitionCoordinator?.isInteractive == true)
            && !ugoiraIsScrubbing
        #endif
    }

    @objc private func handleZoomEdgeHotZoneGate(_ gate: PixAPZoomEdgeHotZoneGateGesture) {
        zoomEdgeDismissDriver.handleGate(
            gate,
            in: self,
            heroAlignment: .center,
            sourceViewProvider: { [weak self] in
                self?.zoomSourceViewProvider?()
            },
            initialSourceView: initialZoomSourceView,
            onWillBeginDismiss: { [weak self] in
                self?.dismissMangaTip(animated: false)
            }
        )
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === zoomEdgeGate, let gate = gestureRecognizer as? PixAPZoomEdgeHotZoneGateGesture {
            return gate.evaluateTouch(touch)
        }
        let loc = touch.location(in: view)
        if gestureRecognizer === fallbackRightEdgePan {
            return canTriggerRightEdgeDismiss
                && !isChromeRegionBlocked(at: loc)
                && loc.x >= view.bounds.width - PixAPZoomEdgeHotZoneGateGesture.hotZoneWidth
        }
        if gestureRecognizer === pullDownPan {
            return !isInteractiveDismissBlocked(at: loc)
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        #if targetEnvironment(macCatalyst)
        if gestureRecognizer === macDesktopState.scrollWheelGesture {
            return !isBlockingInteractionForComicTranslationGuide
                && !macDesktopState.isScrubbingZoomSlider
                && presentedViewController == nil
        }
        #endif
        if gestureRecognizer === zoomEdgeGate, let gate = gestureRecognizer as? PixAPZoomEdgeHotZoneGateGesture {
            guard !isChromeRegionBlocked(at: gate.touchDownLocation) else { return false }
            return gate.matchesInwardDirection(in: view)
        }
        if gestureRecognizer === fallbackRightEdgePan, let pan = gestureRecognizer as? UIScreenEdgePanGestureRecognizer {
            guard canTriggerRightEdgeDismiss,
                  !isChromeRegionBlocked(at: pan.location(in: view)) else {
                return false
            }
            let vel = pan.velocity(in: view)
            let tr = pan.translation(in: view)
            let useVel = abs(vel.x) > 1 || abs(vel.y) > 1
            let dx = useVel ? vel.x : tr.x
            let dy = useVel ? vel.y : tr.y
            return dx < 0 && abs(dx) >= abs(dy) * 0.7
        }
        if gestureRecognizer === pullDownPan, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let loc = pan.location(in: view)
            if isInteractiveDismissBlocked(at: loc) {
                return false
            }
            let vel = pan.velocity(in: view)
            let tr = pan.translation(in: view)
            let dy = abs(vel.y) > 1 ? vel.y : tr.y
            let dx = abs(vel.x) > 1 ? vel.x : tr.x
            return dy > 0 && abs(dy) > abs(dx) * 1.15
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
            return canTriggerLeftEdgeDismiss || canTriggerRightEdgeDismiss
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
            return otherGestureRecognizer.view?.isDescendant(of: pageVC.view) != true
        }
        return false
    }

    @objc private func handlePullDownPan(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: view)
        let velocity = pan.velocity(in: view)
        let dy = max(0, translation.y)
        let progress = min(1, dy / max(220, view.bounds.height * 0.36))

        switch pan.state {
        case .began:
            dismissMangaTip(animated: true)
            fallthrough
        case .changed:
            let scale = max(0.72, 1.0 - progress * 0.24)
            pageVC.view.transform = CGAffineTransform(translationX: translation.x * 0.45, y: dy)
                .scaledBy(x: scale, y: scale)
            pageVC.view.layer.cornerRadius = progress * 28
            pageVC.view.clipsToBounds = true
            let chromeAlpha = chromeVisible ? max(0, 1 - progress * 2.2) : 0
            topBar.alpha = chromeAlpha
            bottomBar.alpha = chromeAlpha
            if isUgoira {
                ugoiraBar.alpha = chromeAlpha
            }
            view.backgroundColor = UIColor.black.withAlphaComponent(max(0, 1 - progress * 0.92))

        case .ended, .cancelled, .failed:
            let shouldDismiss = pan.state == .ended && (dy > 110 || (dy > 36 && velocity.y > 750))
            if shouldDismiss {
                if UIAccessibility.isReduceMotionEnabled {
                    dismiss(animated: false)
                } else {
                    UIView.animate(springDuration: 0.24, bounce: 0.0) {
                        self.pageVC.view.transform = CGAffineTransform(
                            translationX: translation.x * 0.45,
                            y: self.view.bounds.height * 0.42
                        ).scaledBy(x: 0.72, y: 0.72)
                        self.pageVC.view.alpha = 0
                        self.topBar.alpha = 0
                        self.bottomBar.alpha = 0
                        self.ugoiraBar.alpha = 0
                        self.view.backgroundColor = .clear
                    } completion: { _ in
                        self.dismiss(animated: false)
                    }
                }
            } else {
                UIView.animate(springDuration: 0.34, bounce: 0.14) {
                    self.pageVC.view.transform = .identity
                    self.pageVC.view.layer.cornerRadius = 0
                    self.topBar.alpha = self.chromeVisible ? 1 : 0
                    self.bottomBar.alpha = self.chromeVisible ? 1 : 0
                    if self.isUgoira {
                        self.ugoiraBar.alpha = self.chromeVisible ? 1 : 0
                    }
                    self.view.backgroundColor = .black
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
            dismissMangaTip(animated: true)
            let scale = 1.0 - progress * 0.08
            pageVC.view.transform = CGAffineTransform(translationX: dx, y: 0)
                .scaledBy(x: scale, y: scale)
            pageVC.view.layer.cornerRadius = progress * 28
            pageVC.view.clipsToBounds = true
            let chromeAlpha = chromeVisible ? max(0, 1 - progress * 2.0) : 0
            topBar.alpha = chromeAlpha
            bottomBar.alpha = chromeAlpha
            if isUgoira {
                ugoiraBar.alpha = chromeAlpha
            }
            view.backgroundColor = UIColor.black.withAlphaComponent(max(0, 1 - progress * 1.1))

        case .ended, .cancelled, .failed:
            let fast = velocity.x < -650
            let shouldDismiss = pan.state == .ended && (absDx > view.bounds.width * 0.28 || fast)
            if shouldDismiss {
                let targetX = -view.bounds.width
                UIView.animate(springDuration: 0.26, bounce: 0.0) {
                    self.pageVC.view.transform = CGAffineTransform(translationX: targetX, y: 0)
                    self.pageVC.view.alpha = 0.2
                    self.topBar.alpha = 0
                    self.bottomBar.alpha = 0
                    self.ugoiraBar.alpha = 0
                    self.view.backgroundColor = .clear
                } completion: { _ in
                    self.dismiss(animated: false)
                }
            } else {
                UIView.animate(springDuration: 0.30, bounce: 0.12) {
                    self.pageVC.view.transform = .identity
                    self.pageVC.view.layer.cornerRadius = 0
                    self.topBar.alpha = self.chromeVisible ? 1 : 0
                    self.bottomBar.alpha = self.chromeVisible ? 1 : 0
                    if self.isUgoira {
                        self.ugoiraBar.alpha = self.chromeVisible ? 1 : 0
                    }
                    self.view.backgroundColor = .black
                } completion: { _ in
                    self.pageVC.view.clipsToBounds = false
                }
            }
        default:
            break
        }
    }

    override var canBecomeFirstResponder: Bool { true }

    private func registerLifecycleObservers() {
        let center = NotificationCenter.default
        let resignObs = center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.pauseUgoiraForLifecycle()
        }
        let bgObs = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.pauseUgoiraForLifecycle()
        }
        let activeObs = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.syncUgoiraPlaybackState()
            self?.comicTranslationGuideView?.restartPulseAnimationIfNeeded()
        }
        let memObs = center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.ugoiraPlayer?.handleMemoryWarning()
                self?.currentPageController?.downgradeToScreenResolutionIfUnzoomed()
            }
        }
        lifecycleObservers = [resignObs, bgObs, activeObs, memObs]
    }

    override func present(
        _ viewControllerToPresent: UIViewController,
        animated flag: Bool,
        completion: (() -> Void)? = nil
    ) {
        let coversScreen = viewControllerToPresent.modalPresentationStyle == .fullScreen
            || viewControllerToPresent.modalPresentationStyle == .overFullScreen
        if coversScreen {
            pauseUgoiraForLifecycle()
        }
        super.present(viewControllerToPresent, animated: flag, completion: completion)
    }

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        let wasDismissingChildModal = presentedViewController != nil
        super.dismiss(animated: flag) { [weak self] in
            completion?()
            if wasDismissingChildModal {
                self?.syncUgoiraPlaybackState()
                self?.recheckComicTranslationGuideAfterModalDismissal()
                #if targetEnvironment(macCatalyst)
                self?.becomeFirstResponder()
                #endif
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncComicTranslationGuideLayout()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isViewCurrentlyVisible = true
        becomeFirstResponder()
        syncUgoiraPlaybackState()
        showMangaTipIfNeeded()
        comicTranslationGuideView?.restartPulseAnimationIfNeeded()
        recheckComicTranslationGuideAfterModalDismissal()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isViewCurrentlyVisible = false
        pauseUgoiraForLifecycle()
        mangaTipDismissWorkItem?.cancel()
        mangaTipDismissWorkItem = nil
        if isBeingDismissed || isMovingFromParent {
            tearDownComicTranslationGuideWithoutMarkingSeen()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent {
            tearDownComicTranslationGuideWithoutMarkingSeen()
            clearOCROverlay()
            releaseUgoiraResources()
            for child in pageVC.viewControllers ?? [] {
                (child as? ZoomableImagePageController)?.releaseResourcesOnDismiss()
            }
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        if isBlockingInteractionForComicTranslationGuide {
            return []
        }
        var commands: [UIKeyCommand] = [
            UIKeyCommand(
                title: l10n("close", fallback: "关闭"),
                action: #selector(handleClose),
                input: UIKeyCommand.inputEscape,
                modifierFlags: []
            ),
            UIKeyCommand(
                title: l10n("save_current_page", fallback: "保存当前页"),
                action: #selector(handleSave),
                input: "s",
                modifierFlags: .command
            ),
            UIKeyCommand(
                title: l10n("copy_original_image", fallback: "复制原图"),
                action: #selector(handleCopyImage),
                input: "c",
                modifierFlags: .command
            ),
            UIKeyCommand(
                title: l10n("bookmark", fallback: "收藏"),
                action: #selector(handleBookmark),
                input: "l",
                modifierFlags: .command
            ),
        ]
        if pages.count > 1 {
            let rtl = isMangaRTL
            commands.append(
                UIKeyCommand(
                    title: rtl
                        ? l10n("next_page", fallback: "下一页")
                        : l10n("previous_page", fallback: "上一页"),
                    action: #selector(handleLeftArrowKey),
                    input: UIKeyCommand.inputLeftArrow,
                    modifierFlags: []
                )
            )
            commands.append(
                UIKeyCommand(
                    title: rtl
                        ? l10n("previous_page", fallback: "上一页")
                        : l10n("next_page", fallback: "下一页"),
                    action: #selector(handleRightArrowKey),
                    input: UIKeyCommand.inputRightArrow,
                    modifierFlags: []
                )
            )
        }
        #if targetEnvironment(macCatalyst)
        appendMacKeyCommands(into: &commands)
        #endif
        return commands
    }

    // MARK: - Chrome UI

    private func buildTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        var closeConfig = UIButton.Configuration.glass()
        closeConfig.cornerStyle = .capsule
        closeConfig.image = UIImage(
            systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        closeConfig.baseForegroundColor = .white
        closeConfig.contentInsets = .zero
        closeButton.configuration = closeConfig
        closeButton.applyLiquidGlassButtonStyle()
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)
        closeButton.accessibilityLabel = l10n("close", fallback: "关闭")
        topBar.addSubview(closeButton)

        pagePill.translatesAutoresizingMaskIntoConstraints = false
        pagePill.cornerConfiguration = .capsule()
        pageLabel.translatesAutoresizingMaskIntoConstraints = false
        pageLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        pageLabel.textColor = .white
        pagePill.contentView.addSubview(pageLabel)
        topBar.addSubview(pagePill)

        var hdConfig = UIButton.Configuration.glass()
        hdConfig.cornerStyle = .capsule
        hdConfig.title = "HD"
        hdConfig.baseForegroundColor = .white
        hdConfig.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        hdConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .bold)
            return out
        }
        hdButton.configuration = hdConfig
        hdButton.applyLiquidGlassButtonStyle()
        hdButton.translatesAutoresizingMaskIntoConstraints = false
        hdButton.addTarget(self, action: #selector(handleToggleHD), for: .touchUpInside)
        hdButton.accessibilityLabel = l10n("toggle_original_image", fallback: "切换原图")
        topBar.addSubview(hdButton)

        var moreConfig = UIButton.Configuration.glass()
        moreConfig.cornerStyle = .capsule
        moreConfig.image = UIImage(
            systemName: "ellipsis",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        moreConfig.baseForegroundColor = .white
        moreConfig.contentInsets = .zero
        moreButton.configuration = moreConfig
        moreButton.applyLiquidGlassButtonStyle()
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.showsMenuAsPrimaryAction = true
        moreButton.accessibilityLabel = l10n("more", fallback: "更多")
        topBar.addSubview(moreButton)
        rebuildTopMoreMenu()

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            closeButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            closeButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44),

            pagePill.centerXAnchor.constraint(equalTo: topBar.centerXAnchor),
            pagePill.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            pagePill.heightAnchor.constraint(equalToConstant: 32),

            pageLabel.leadingAnchor.constraint(equalTo: pagePill.contentView.leadingAnchor, constant: 14),
            pageLabel.trailingAnchor.constraint(equalTo: pagePill.contentView.trailingAnchor, constant: -14),
            pageLabel.centerYAnchor.constraint(equalTo: pagePill.contentView.centerYAnchor),

            moreButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            moreButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 44),
            moreButton.heightAnchor.constraint(equalToConstant: 44),

            hdButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -8),
            hdButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            hdButton.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    private func buildBottomBar() {
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.cornerConfiguration = .capsule()
        view.addSubview(bottomBar)

        bottomStack.axis = .horizontal
        bottomStack.alignment = .center
        bottomStack.spacing = 8
        bottomStack.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.contentView.addSubview(bottomStack)

        configureActionButton(saveButton, symbol: "arrow.down.circle", label: l10n("save_original_image", fallback: "保存原图"), action: #selector(handleSave))
        // 用户决策：大图查看页底栏爱心长按直接执行私密收藏并弹出底部轻提示「已私密收藏」。
        configureActionButton(bookmarkButton, symbol: "heart", label: l10n("bookmark", fallback: "收藏"), action: #selector(handleBookmark))
        let heartLongPress = UILongPressGestureRecognizer(target: self, action: #selector(handleBookmarkLongPress(_:)))
        heartLongPress.minimumPressDuration = 0.4
        bookmarkButton.addGestureRecognizer(heartLongPress)
        #if targetEnvironment(macCatalyst)
        configureMacBookmarkContextMenu()
        #endif
        // 用户决策：开启图片翻译功能后，在大图浏览底部工具栏的收藏（爱心）与分享按钮之间展示无对话气泡的纯净「文A」图标入口。
        // 保留单入口直达底栏（不重复堆回右上角菜单）：4 按钮总宽仅 228pt（4×46 + 3×8 + 20），在 375pt 小屏也留有充足余量，且加载菊花/高亮/引导防误触均由 `updateTranslateButtonAppearance()` 统一同步。
        configureActionButton(translateButton, symbol: "translate", label: l10n("ocr_translate_image", fallback: "翻译图片文字"), action: #selector(handleTranslateButtonTap))
        configureActionButton(shareButton, symbol: "square.and.arrow.up", label: l10n("share", fallback: "分享"), action: nil)
        shareButton.showsMenuAsPrimaryAction = true
        rebuildShareMenu()

        [saveButton, bookmarkButton, translateButton, shareButton].forEach { bottomStack.addArrangedSubview($0) }
        updateTranslateButtonAppearance()

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bottomBar.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14),
            bottomBar.heightAnchor.constraint(equalToConstant: 50),

            bottomStack.leadingAnchor.constraint(equalTo: bottomBar.contentView.leadingAnchor, constant: 10),
            bottomStack.trailingAnchor.constraint(equalTo: bottomBar.contentView.trailingAnchor, constant: -10),
            bottomStack.topAnchor.constraint(equalTo: bottomBar.contentView.topAnchor, constant: 3),
            bottomStack.bottomAnchor.constraint(equalTo: bottomBar.contentView.bottomAnchor, constant: -3),
        ])
    }

    private func configureActionButton(_ button: UIButton, symbol: String, label: String, action: Selector?) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        )
        config.baseForegroundColor = .white
        config.contentInsets = .zero
        button.configuration = config
        button.applyLiquidGlassButtonStyle()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
        if let action {
            button.addTarget(self, action: action, for: .touchUpInside)
        }
        // Priority 999 prevents horizontal `UIStackView` hidden-view zero-width constraint conflicts when `translateButton` is hidden.
        let widthConstraint = button.widthAnchor.constraint(equalToConstant: 46)
        widthConstraint.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            widthConstraint,
            button.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    // MARK: - Manga RTL Floating Tip Pill

    private func buildMangaTipPill() {
        // 用户决策：默认关闭「大图查看漫画时向右翻页」开关；开启后查看多页漫画大图采用右滑进入下一页，且每次打开漫画大图均显示「漫画右滑翻页」轻量提示。
        mangaTipPill.translatesAutoresizingMaskIntoConstraints = false
        mangaTipPill.cornerConfiguration = .capsule()
        mangaTipPill.isUserInteractionEnabled = false
        mangaTipPill.alpha = 0
        mangaTipPill.isHidden = true
        view.addSubview(mangaTipPill)

        let iconView = UIImageView(
            image: UIImage(
                systemName: "arrow.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
            )
        )
        iconView.tintColor = .white
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        mangaTipLabel.text = l10n("manga_zoom_rtl_tip", fallback: "漫画右滑翻页")
        mangaTipLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        mangaTipLabel.textColor = .white
        mangaTipLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [iconView, mangaTipLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        mangaTipPill.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            mangaTipPill.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            mangaTipPill.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            mangaTipPill.heightAnchor.constraint(equalToConstant: 32),

            stack.leadingAnchor.constraint(equalTo: mangaTipPill.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: mangaTipPill.contentView.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: mangaTipPill.contentView.centerYAnchor),
        ])
    }

    private func showMangaTipIfNeeded() {
        guard !didShowMangaTip, isMangaRTL else { return }
        didShowMangaTip = true

        mangaTipDismissWorkItem?.cancel()
        mangaTipPill.isHidden = false
        if UIAccessibility.isReduceMotionEnabled {
            mangaTipPill.alpha = 1
            mangaTipPill.transform = .identity
        } else {
            mangaTipPill.alpha = 0
            mangaTipPill.transform = CGAffineTransform(translationX: 0, y: -8).scaledBy(x: 0.94, y: 0.94)
            UIView.animate(springDuration: 0.36, bounce: 0.16) {
                self.mangaTipPill.alpha = 1
                self.mangaTipPill.transform = .identity
            }
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.dismissMangaTip(animated: true)
        }
        mangaTipDismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: workItem)
    }

    func dismissMangaTip(animated: Bool) {
        mangaTipDismissWorkItem?.cancel()
        mangaTipDismissWorkItem = nil
        guard !mangaTipPill.isHidden else { return }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                self.mangaTipPill.alpha = 0
                self.mangaTipPill.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.96, y: 0.96)
            } completion: { _ in
                self.mangaTipPill.isHidden = true
                self.mangaTipPill.transform = .identity
            }
        } else {
            mangaTipPill.alpha = 0
            mangaTipPill.transform = .identity
            mangaTipPill.isHidden = true
        }
    }

    // MARK: - Ugoira Liquid Glass Scrubber Bar & Auto-Playback

    private func buildUgoiraScrubberBar() {
        // 用户决策：全屏大图直接自动播放 Ugoira 动图并配备液态玻璃风格帧进度条，不做倍速控制。
        ugoiraBar.translatesAutoresizingMaskIntoConstraints = false
        ugoiraBar.cornerConfiguration = .capsule()
        ugoiraBar.isHidden = !isUgoira
        ugoiraBar.alpha = isUgoira ? 1 : 0
        view.addSubview(ugoiraBar)

        var playCfg = UIButton.Configuration.plain()
        playCfg.image = UIImage(
            systemName: "pause.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        playCfg.baseForegroundColor = .white
        playCfg.contentInsets = .zero
        ugoiraPlayPauseButton.configuration = playCfg
        ugoiraPlayPauseButton.applyLiquidGlassButtonStyle()
        ugoiraPlayPauseButton.translatesAutoresizingMaskIntoConstraints = false
        ugoiraPlayPauseButton.accessibilityLabel = l10n("play_pause", fallback: "播放或暂停")
        ugoiraPlayPauseButton.addTarget(self, action: #selector(handleUgoiraTogglePlay), for: .touchUpInside)

        ugoiraSlider.translatesAutoresizingMaskIntoConstraints = false
        #if targetEnvironment(macCatalyst)
        ugoiraSlider.preferredBehavioralStyle = .pad
        #endif
        ugoiraSlider.minimumValue = 0
        ugoiraSlider.maximumValue = 1
        ugoiraSlider.value = 0
        ugoiraSlider.isContinuous = true
        ugoiraSlider.minimumTrackTintColor = .white
        ugoiraSlider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.28)
        ugoiraSlider.addTarget(self, action: #selector(handleUgoiraScrubBegan), for: .touchDown)
        ugoiraSlider.addTarget(self, action: #selector(handleUgoiraScrubChanged), for: .valueChanged)
        ugoiraSlider.addTarget(
            self,
            action: #selector(handleUgoiraScrubEnded),
            for: [.touchUpInside, .touchUpOutside, .touchCancel]
        )

        ugoiraFrameLabel.translatesAutoresizingMaskIntoConstraints = false
        ugoiraFrameLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        ugoiraFrameLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        ugoiraFrameLabel.textAlignment = .right
        ugoiraFrameLabel.text = "…"
        ugoiraFrameLabel.isUserInteractionEnabled = true
        ugoiraFrameLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleUgoiraRetryLabelTap)))
        ugoiraFrameLabel.setContentHuggingPriority(.required, for: .horizontal)
        ugoiraFrameLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [ugoiraPlayPauseButton, ugoiraSlider, ugoiraFrameLabel])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        ugoiraBar.contentView.addSubview(stack)

        let safe = view.safeAreaLayoutGuide
        let preferredWidth = ugoiraBar.widthAnchor.constraint(equalToConstant: 320)
        preferredWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            ugoiraBar.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            ugoiraBar.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -12),
            ugoiraBar.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 20),
            ugoiraBar.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -20),
            preferredWidth,
            ugoiraBar.heightAnchor.constraint(equalToConstant: 44),

            ugoiraPlayPauseButton.widthAnchor.constraint(equalToConstant: 34),
            ugoiraPlayPauseButton.heightAnchor.constraint(equalToConstant: 34),

            stack.leadingAnchor.constraint(equalTo: ugoiraBar.contentView.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: ugoiraBar.contentView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: ugoiraBar.contentView.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: ugoiraBar.contentView.bottomAnchor, constant: -4),
        ])
    }

    private var isUgoiraPlaybackAllowed: Bool {
        isViewCurrentlyVisible
            && view.window != nil
            && presentedViewController == nil
            && UIApplication.shared.applicationState == .active
    }

    private func ugoiraZoomMaxPixelDimension() -> CGFloat {
        let fallbackSize = view.window?.bounds.size ?? CGSize(width: 430, height: 932)
        let boundsSize = view.bounds.size.width > 10 ? view.bounds.size : fallbackSize
        let scale = max(traitCollection.displayScale, 2.0)
        let baseSide = max(
            min(boundsSize.width, boundsSize.height) * 1.35,
            max(boundsSize.width, boundsSize.height) * 0.75
        )
        return min(1600, max(1080, ceil(baseSide * scale)))
    }

    private func ensureUgoiraPlayer() -> UgoiraFramePlayer {
        if let existing = ugoiraPlayer {
            existing.updateMaxPixelDimension(ugoiraZoomMaxPixelDimension())
            return existing
        }
        let player = UgoiraFramePlayer(maxPixelDimension: ugoiraZoomMaxPixelDimension())
        player.onFrame = { [weak self] image, index, total in
            guard let self else { return }
            self.ugoiraCurrentFrameIndex = index
            self.ugoiraTotalFrameCount = total
            self.currentPageController?.setUgoiraFrame(image)
            if self.chromeVisible || self.ugoiraBar.alpha > 0.01 {
                if !self.ugoiraIsScrubbing {
                    self.ugoiraSlider.value = Float(index)
                }
                self.ugoiraFrameLabel.text = "\(index + 1) / \(total)"
            }
        }
        player.onAllFramesFailed = { [weak self] in
            self?.handleUgoiraLoadFailure()
        }
        player.shouldContinuePlaying = { [weak self] in
            guard let self else { return false }
            return self.isUgoira
                && self.ugoiraIsPlaying
                && !self.ugoiraIsScrubbing
                && self.isUgoiraPlaybackAllowed
        }
        ugoiraPlayer = player
        return player
    }

    private func configureInitialUgoiraPlayback() {
        ugoiraLoadFailed = false
        if initialUgoiraFrames.count >= 2 {
            startUgoiraPlayer(with: initialUgoiraFrames)
        } else if initialUgoiraImages.count >= 2 {
            let player = ensureUgoiraPlayer()
            player.configure(predecodedImages: initialUgoiraImages, delays: initialUgoiraDelays)
            activateUgoiraControls(frameCount: player.frameCount)
        } else {
            setUgoiraLoadingUI()
            fetchAndConfigureUgoiraFrames()
        }
    }

    private func setUgoiraLoadingUI() {
        ugoiraLoadFailed = false
        ugoiraSlider.isEnabled = false
        ugoiraPlayPauseButton.isEnabled = false
        ugoiraFrameLabel.text = "…"
        var cfg = ugoiraPlayPauseButton.configuration
        cfg?.image = UIImage(
            systemName: "pause.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        ugoiraPlayPauseButton.configuration = cfg
        ugoiraPlayPauseButton.accessibilityLabel = l10n("play_pause", fallback: "播放或暂停")
    }

    private func activateUgoiraControls(frameCount: Int) {
        ugoiraLoadFailed = false
        ugoiraTotalFrameCount = frameCount
        ugoiraCurrentFrameIndex = 0
        ugoiraIsPlaying = true
        ugoiraSlider.isEnabled = true
        ugoiraPlayPauseButton.isEnabled = true
        ugoiraSlider.minimumValue = 0
        ugoiraSlider.maximumValue = Float(max(1, frameCount - 1))
        ugoiraSlider.value = 0
        ugoiraFrameLabel.text = "1 / \(frameCount)"
        updateUgoiraControls()
        syncUgoiraPlaybackState()
    }

    private func startUgoiraPlayer(with frames: [ArtworkDetailPayload.UgoiraFrame]) {
        guard frames.count >= 2 else {
            handleUgoiraLoadFailure()
            return
        }
        let player = ensureUgoiraPlayer()
        player.configure(frames: frames, maxPixelDimension: ugoiraZoomMaxPixelDimension())
        activateUgoiraControls(frameCount: player.frameCount)
    }

    private func fetchAndConfigureUgoiraFrames() {
        guard isUgoira, artworkID > 0 else {
            handleUgoiraLoadFailure()
            return
        }
        ugoiraLoadTask?.cancel()
        ugoiraLoadGeneration &+= 1
        let gen = ugoiraLoadGeneration
        let id = artworkID
        setUgoiraLoadingUI()

        ugoiraLoadTask = Task { @MainActor [weak self] in
            let frames = await NativeCoreService.shared.fetchUgoiraFrames(illustId: id)
            guard let self, !Task.isCancelled, self.ugoiraLoadGeneration == gen else { return }
            self.ugoiraLoadTask = nil
            guard frames.count >= 2 else {
                self.handleUgoiraLoadFailure()
                return
            }
            self.initialUgoiraFrames = frames
            self.startUgoiraPlayer(with: frames)
        }
    }

    private func handleUgoiraLoadFailure() {
        ugoiraPlayer?.pause()
        ugoiraLoadFailed = true
        ugoiraIsPlaying = false
        ugoiraTotalFrameCount = 0
        ugoiraSlider.isEnabled = false
        ugoiraPlayPauseButton.isEnabled = true
        var cfg = ugoiraPlayPauseButton.configuration
        cfg?.image = UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        ugoiraPlayPauseButton.configuration = cfg
        ugoiraPlayPauseButton.accessibilityLabel = l10n("retry", fallback: "重试")
        ugoiraFrameLabel.text = l10n("retry", fallback: "重试")
        NativeHUD.showError(l10n("load_failed", fallback: "加载图片失败"))
    }

    private func updateUgoiraControls() {
        guard !ugoiraLoadFailed else { return }
        var cfg = ugoiraPlayPauseButton.configuration
        cfg?.image = UIImage(
            systemName: ugoiraIsPlaying ? "pause.fill" : "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        ugoiraPlayPauseButton.configuration = cfg
        ugoiraPlayPauseButton.accessibilityLabel = l10n("play_pause", fallback: "播放或暂停")
    }

    // 用户决策：动图默认自动播放，退后台或不可见时立即暂停 CADisplayLink，回到前景可见时自动续播。
    private func syncUgoiraPlaybackState() {
        guard isUgoira, let player = ugoiraPlayer, player.hasFrames else { return }
        player.updateMaxPixelDimension(ugoiraZoomMaxPixelDimension())
        if ugoiraIsPlaying && !ugoiraIsScrubbing && isUgoiraPlaybackAllowed {
            if !player.isPlaying {
                player.play()
            }
        } else {
            player.pause()
        }
    }

    private func pauseUgoiraForLifecycle() {
        ugoiraPlayer?.pause()
    }

    @objc private func handleUgoiraRetryLabelTap() {
        guard ugoiraLoadFailed else { return }
        PixAPHaptics.selection()
        fetchAndConfigureUgoiraFrames()
    }

    @objc func handleUgoiraTogglePlay() {
        if ugoiraLoadFailed {
            PixAPHaptics.selection()
            fetchAndConfigureUgoiraFrames()
            return
        }
        guard let player = ugoiraPlayer, player.hasFrames else { return }
        PixAPHaptics.selection()
        ugoiraIsPlaying.toggle()
        updateUgoiraControls()
        syncUgoiraPlaybackState()
    }

    @objc private func handleUgoiraScrubBegan() {
        guard let player = ugoiraPlayer, player.hasFrames else { return }
        ugoiraWasPlayingBeforeScrub = ugoiraIsPlaying
        ugoiraIsScrubbing = true
        player.pause()
    }

    @objc private func handleUgoiraScrubChanged() {
        guard let player = ugoiraPlayer, player.hasFrames else { return }
        let count = player.frameCount
        let target = min(max(0, Int(round(ugoiraSlider.value))), count - 1)
        if target != ugoiraCurrentFrameIndex {
            ugoiraCurrentFrameIndex = target
            ugoiraFrameLabel.text = "\(target + 1) / \(count)"
            player.seek(to: target)
        }
    }

    @objc private func handleUgoiraScrubEnded() {
        guard let player = ugoiraPlayer, player.hasFrames else { return }
        let count = player.frameCount
        let target = min(max(0, Int(round(ugoiraSlider.value))), count - 1)
        ugoiraIsScrubbing = false
        ugoiraCurrentFrameIndex = target
        ugoiraFrameLabel.text = "\(target + 1) / \(count)"
        player.seek(to: target)
        if ugoiraWasPlayingBeforeScrub {
            ugoiraIsPlaying = true
            updateUgoiraControls()
            syncUgoiraPlaybackState()
        }
    }

    private func rebuildTopMoreMenu() {
        let reverseSearchAction = UIAction(
            title: l10n("reverse_image_search", fallback: "以图搜图"),
            image: UIImage(systemName: "photo.badge.magnifyingglass")
        ) { [weak self] _ in
            self?.handleReverseImageSearch()
        }
        let copyAction = UIAction(
            title: l10n("copy_original_image", fallback: "复制原图"),
            image: UIImage(systemName: "photo.on.rectangle")
        ) { [weak self] _ in
            self?.handleCopyImage()
        }
        moreButton.menu = UIMenu(title: "", children: [reverseSearchAction, copyAction])
    }

    private func rebuildShareMenu() {
        let shareAction = UIAction(
            title: l10n("share_image", fallback: "分享图片"),
            image: UIImage(systemName: "square.and.arrow.up")
        ) { [weak self] _ in
            self?.handleShare()
        }
        let copyAction = UIAction(
            title: l10n("copy_original_image", fallback: "复制原图"),
            image: UIImage(systemName: "photo.on.rectangle")
        ) { [weak self] _ in
            self?.handleCopyImage()
        }
        shareButton.menu = UIMenu(title: "", children: [shareAction, copyAction])
    }

    func updatePageIndicator() {
        pagePill.isHidden = pages.count <= 1
        pageLabel.text = "\(currentIndex + 1) / \(max(1, pages.count))"
        #if targetEnvironment(macCatalyst)
        updateMacPageArrowVisibility()
        #endif
    }

    private func updateHDAppearance() {
        hdButton.isHidden = hideHDToggle
        var config = hdButton.configuration
        config?.baseForegroundColor = preferOriginal ? .systemYellow : .white.withAlphaComponent(0.85)
        hdButton.configuration = config
    }

    private func updateBookmarkAppearance() {
        var config = bookmarkButton.configuration
        config?.image = UIImage(
            systemName: isBookmarked ? "heart.fill" : "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        )
        config?.baseForegroundColor = isBookmarked ? .systemPink : .white
        bookmarkButton.configuration = config
    }

    private func updateTranslateButtonAppearance() {
        let available = isImageTranslationAvailable
        translateButton.isHidden = !available
        guard available else { return }
        let isTranslatingNow = ocrTask != nil
        var config = translateButton.configuration ?? UIButton.Configuration.plain()
        config.showsActivityIndicator = isTranslatingNow
        config.image = isTranslatingNow
            ? nil
            : PixAPTranslateIcon.uiImage(size: 22, lineWidth: 1.9)
        config.baseForegroundColor = isOCROverlayActive ? AppleThemeTokens.pixivBlue : .white
        translateButton.configuration = config
        translateButton.accessibilityLabel = isOCROverlayActive
            ? l10n("ocr_hide_translation", fallback: "隐藏图片翻译")
            : l10n("ocr_translate_image", fallback: "翻译图片文字")
    }

    @objc private func handleTranslateButtonTap() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        handleToggleOCRTranslation()
    }

    private func toggleChrome() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        #if targetEnvironment(macCatalyst)
        becomeFirstResponder()
        #endif
        chromeVisible.toggle()
        if !chromeVisible {
            dismissMangaTip(animated: true)
        } else if isUgoira && ugoiraTotalFrameCount > 0 {
            if !ugoiraIsScrubbing {
                ugoiraSlider.value = Float(ugoiraCurrentFrameIndex)
            }
            ugoiraFrameLabel.text = "\(ugoiraCurrentFrameIndex + 1) / \(ugoiraTotalFrameCount)"
        }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.topBar.alpha = self.chromeVisible ? 1 : 0
            self.bottomBar.alpha = self.chromeVisible ? 1 : 0
            #if targetEnvironment(macCatalyst)
            self.macDesktopState.leftPageButton.alpha = self.chromeVisible ? 1 : 0
            self.macDesktopState.rightPageButton.alpha = self.chromeVisible ? 1 : 0
            #endif
            if self.isUgoira {
                self.ugoiraBar.alpha = self.chromeVisible ? 1 : 0
            }
            self.setNeedsStatusBarAppearanceUpdate()
        }
    }

    // MARK: - Actions

    @objc func handleClose() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        dismiss(animated: true)
    }

    @objc private func handleToggleHD() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        preferOriginal.toggle()
        PixAPHaptics.selection()
        updateHDAppearance()
        if let current = currentPageController {
            current.setPreferOriginal(preferOriginal)
            // Flush UIPageViewController's pre-created neighbor pages so swiping to adjacent
            // pages immediately uses the updated `preferOriginal` setting.
            pageVC.setViewControllers([current], direction: .forward, animated: false)
        }
    }

    // MARK: - VLM Comic Bubble Translation & Local Typesetting Overlay

    private var currentTranslationTargetLanguage: AppLanguagePolicy {
        let raw = TranslationSettingsStore.shared.currentLanguage
        return raw.isJapanese ? .zhCN : raw
    }

    private var isAutoTranslateOnSwipeEnabled: Bool {
        isImageTranslationAvailable && TranslationSettingsStore.shared.autoTranslateImagesOnSwipe
    }

    private var effectiveImagePrefetchPages: Int {
        guard isAutoTranslateOnSwipeEnabled else { return 0 }
        return min(
            max(TranslationSettingsStore.shared.imagePrefetchPages, 0),
            TranslationSettingsStore.maxImagePrefetchPages
        )
    }

    private func handleToggleOCRTranslation() {
        guard isImageTranslationAvailable else {
            if isOCROverlayActive || ocrTask != nil || isAutoTranslateSessionActive {
                clearOCROverlay(endAutoSession: true)
            }
            return
        }
        if isOCROverlayActive || ocrTask != nil {
            PixAPHaptics.selection()
            clearOCROverlay(endAutoSession: true)
            return
        }
        startOCRTranslationForCurrentPage(userInitiated: true)
    }

    private func clearOCROverlay(endAutoSession: Bool = true) {
        tearDownComicTranslationGuideWithoutMarkingSeen()
        ocrGeneration &+= 1
        ocrTask?.cancel()
        ocrTask = nil
        ocrPrefetchTask?.cancel()
        ocrPrefetchTask = nil
        if endAutoSession {
            isAutoTranslateSessionActive = false
            inFlightPageTranslationTasks.values.forEach { $0.task.cancel() }
            inFlightPageTranslationTasks.removeAll()
        }
        isOCROverlayActive = false
        for child in pageVC.viewControllers ?? [] {
            (child as? ZoomableImagePageController)?.clearOCRBubbles()
        }
        updateTranslateButtonAppearance()
    }

    private func cancelPrefetchAndOutOfWindowTasks(keepCurrentPage: Bool) {
        ocrPrefetchTask?.cancel()
        ocrPrefetchTask = nil
        let prefetchCount = effectiveImagePrefetchPages
        let allowedRange: ClosedRange<Int>? = keepCurrentPage
            ? currentIndex...min(max(currentIndex, pages.count - 1), currentIndex + prefetchCount)
            : nil
        for (idx, entry) in inFlightPageTranslationTasks {
            let shouldKeep = allowedRange?.contains(idx) ?? false
            if !shouldKeep {
                entry.task.cancel()
                inFlightPageTranslationTasks.removeValue(forKey: idx)
            }
        }
    }

    // 用户决策：图片翻译采用单次 VLM 端到端翻译与定位 + 客户端局部像素擦除和 CoreText 竖/横排嵌字；
    // 远程 AI 翻译受限或失败时，自动降级为端侧 Vision 识别 + Apple 系统离线翻译并用同一嵌字引擎渲染；
    // 开启「自动图片翻译」后，首次手动翻译触发连续翻页自动翻译，且仅在当前页完成后按序后台预翻译后续 1~5 页。
    private func startOCRTranslationForCurrentPage(userInitiated: Bool) {
        guard !isUgoira, let pageController = currentPageController else { return }
        if userInitiated {
            PixAPHaptics.selection()
            isAutoTranslateSessionActive = isAutoTranslateOnSwipeEnabled
        }
        ocrGeneration &+= 1
        let gen = ocrGeneration
        let targetPageIndex = currentIndex
        let targetLang = currentTranslationTargetLanguage
        ocrTask?.cancel()
        ocrTask = nil
        // Pause background prefetch while current page needs priority.
        ocrPrefetchTask?.cancel()
        ocrPrefetchTask = nil
        isOCROverlayActive = true
        updateTranslateButtonAppearance()

        // Fast path: reuse cached translation for this page immediately (zero latency & zero duplicate token spend).
        if let cached = pageTranslationCache[targetPageIndex], cached.targetLanguage == targetLang {
            switch cached {
            case .translated(let renderedBlocks, let lang):
                let didAnimateOverlay = !pageController.hasTranslatedBlocks && userInitiated
                if !pageController.hasTranslatedBlocks {
                    pageController.setTranslatedBlocks(renderedBlocks, targetLanguage: lang, animated: userInitiated)
                }
                if userInitiated {
                    PixAPHaptics.notification(.success)
                }
                scheduleComicTranslationGuideIfNeeded(afterFadeIn: didAnimateOverlay)
                schedulePrefetchUpcomingPages()
                return
            case .noText(_, let fromPrefetch):
                // If an earlier background prefetch missed fine text and cached `.noText`, let an
                // explicit user tap retry once using the current page's live bitmap; auto-swipe stays cached.
                if userInitiated && fromPrefetch {
                    break
                }
                if !isAutoTranslateSessionActive {
                    clearOCROverlay(endAutoSession: true)
                    NativeHUD.showInfo(l10n("ocr_no_text_detected", fallback: "未检测到可翻译的文字"))
                } else {
                    if userInitiated {
                        NativeHUD.showInfo(l10n("ocr_no_text_detected", fallback: "未检测到可翻译的文字"))
                    }
                    schedulePrefetchUpcomingPages()
                }
                return
            }
        }

        NativeHUD.showInfo(l10n("ocr_translating_image", fallback: "正在翻译图片…"))
        // Reuse the loaded screen-native bitmap (2560–4096px) rather than decoding a second full-res copy:
        // OpenAICompatibleClient already caps VLM uploads at 1280–1440px / <= 380 KB to save tokens with
        // full readability, and reusing the display bitmap avoids +100 MB double-decode Jetsam spikes.
        // Only returns nil while a blurry pre-load thumbnail is still on screen so thumbnails never cache `.noText`.
        let initialImage = pageController.currentOCRSourceImage

        ocrTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.translatePageInFlight(
                at: targetPageIndex,
                initialImage: initialImage,
                targetLanguage: targetLang,
                isCurrentPage: true,
                allowRetryPrefetchNoText: userInitiated
            )

            guard !Task.isCancelled, self.ocrGeneration == gen, self.isOCROverlayActive, self.currentIndex == targetPageIndex else {
                return
            }
            self.ocrTask = nil
            self.updateTranslateButtonAppearance()

            switch outcome {
            case .cancelled:
                return
            case .translated(let renderedBlocks, let lang):
                guard lang == self.currentTranslationTargetLanguage else {
                    self.clearOCROverlay(endAutoSession: !self.isAutoTranslateSessionActive)
                    return
                }
                guard let activePage = self.currentPageController, activePage.pageIndex == targetPageIndex else {
                    if !self.isAutoTranslateSessionActive {
                        self.clearOCROverlay(endAutoSession: true)
                    }
                    return
                }
                activePage.setTranslatedBlocks(renderedBlocks, targetLanguage: lang, animated: true)
                if userInitiated {
                    PixAPHaptics.notification(.success)
                }
                self.scheduleComicTranslationGuideIfNeeded(afterFadeIn: true)
                self.schedulePrefetchUpcomingPages()
            case .noText:
                if self.isAutoTranslateSessionActive {
                    if userInitiated {
                        NativeHUD.showInfo(self.l10n("ocr_no_text_detected", fallback: "未检测到可翻译的文字"))
                    }
                    self.schedulePrefetchUpcomingPages()
                } else {
                    self.clearOCROverlay(endAutoSession: true)
                    NativeHUD.showInfo(self.l10n("ocr_no_text_detected", fallback: "未检测到可翻译的文字"))
                }
            case .failed(let error, let isFatal):
                if isFatal || !self.isAutoTranslateSessionActive {
                    self.clearOCROverlay(endAutoSession: true)
                }
                self.presentOCRTranslationError(error)
            }
        }
        updateTranslateButtonAppearance()
    }

    private func schedulePrefetchUpcomingPages() {
        ocrPrefetchTask?.cancel()
        ocrPrefetchTask = nil
        guard !isUgoira,
              isAutoTranslateSessionActive,
              isOCROverlayActive,
              pages.count > 1 else {
            return
        }
        let prefetchCount = effectiveImagePrefetchPages
        guard prefetchCount > 0 else { return }

        let startIndex = currentIndex + 1
        let endIndex = min(pages.count - 1, currentIndex + prefetchCount)
        guard startIndex <= endIndex else { return }

        cancelPrefetchAndOutOfWindowTasks(keepCurrentPage: true)
        let targetLang = currentTranslationTargetLanguage

        ocrPrefetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for pageIndex in startIndex...endIndex {
                guard !Task.isCancelled,
                      self.isAutoTranslateSessionActive,
                      self.isOCROverlayActive,
                      self.effectiveImagePrefetchPages > 0 else {
                    return
                }
                if let cached = self.pageTranslationCache[pageIndex], cached.targetLanguage == targetLang {
                    continue
                }
                let outcome = await self.translatePageInFlight(
                    at: pageIndex,
                    initialImage: nil,
                    targetLanguage: targetLang,
                    isCurrentPage: false
                )
                if case .failed(_, let isFatal) = outcome, isFatal {
                    return
                }
            }
        }
    }

    private func translatePageInFlight(
        at pageIndex: Int,
        initialImage: UIImage?,
        targetLanguage: AppLanguagePolicy,
        isCurrentPage: Bool,
        allowRetryPrefetchNoText: Bool = false
    ) async -> PageTranslationOutcome {
        if let cached = pageTranslationCache[pageIndex], cached.targetLanguage == targetLanguage {
            switch cached {
            case .translated(let blocks, let lang):
                return .translated(blocks, lang)
            case .noText(let lang, let fromPrefetch):
                if !(allowRetryPrefetchNoText && fromPrefetch) {
                    return .noText(lang)
                }
            }
        }

        // Deduplicate: if a background prefetch task for this page in the same language is already in-flight,
        // await it instead of issuing a second VLM request and double-spending tokens.
        if let existing = inFlightPageTranslationTasks[pageIndex] {
            if existing.targetLanguage == targetLanguage {
                return await existing.task.value
            }
            existing.task.cancel()
            inFlightPageTranslationTasks.removeValue(forKey: pageIndex)
        }

        let pageModel = pages.indices.contains(pageIndex) ? pages[pageIndex] : nil
        let context = self.translationContext
        let taskID = UUID()
        let expectedCacheEpoch = pageTranslationCacheEpoch

        let task = Task<PageTranslationOutcome, Never> { @MainActor [weak self] in
            guard let self else { return .cancelled }
            defer {
                if self.inFlightPageTranslationTasks[pageIndex]?.id == taskID {
                    self.inFlightPageTranslationTasks.removeValue(forKey: pageIndex)
                }
            }

            let sourceImage: UIImage?
            if let initialImage {
                sourceImage = initialImage
            } else if let pageModel {
                let path = pageModel.previewPath ?? pageModel.originalPath
                let url = pageModel.previewUrl ?? pageModel.originalUrl
                // Cap prefetched OCR/VLM decode at 2560px (well above VLM's 1280–1440px cap and Vision's
                // working scale) so multi-page auto-translate prefetch shares the viewer bucket without RAM spikes.
                let ocrMaxPx: CGFloat = 2560
                if let cached = NativeArtworkImageLoader.shared.cachedImage(
                    path: path,
                    url: url,
                    maxPixelDimension: ocrMaxPx
                ) {
                    sourceImage = cached
                } else {
                    sourceImage = await withCheckedContinuation { continuation in
                        NativeArtworkImageLoader.shared.loadImage(
                            path: path,
                            url: url,
                            priority: isCurrentPage,
                            maxPixelDimension: ocrMaxPx
                        ) { loaded in
                            continuation.resume(returning: loaded)
                        }
                    }
                }
            } else {
                sourceImage = nil
            }

            guard !Task.isCancelled else { return .cancelled }
            guard let sourceImage else {
                return .failed(error: nil, isFatal: false)
            }

            let anchorWorker = Task.detached(priority: isCurrentPage ? .userInitiated : .utility) {
                await ComicVisionOCR.extractAnchors(in: sourceImage)
            }
            let anchors: [ImageTextAnchor] = await withTaskCancellationHandler {
                await anchorWorker.value
            } onCancel: {
                anchorWorker.cancel()
            }
            guard !Task.isCancelled else { return .cancelled }

            let resolvedBlocks: [ImageTranslationBlock]
            do {
                let result = try await TranslationService.shared.translateImage(
                    sourceImage,
                    context: context,
                    anchors: anchors
                )
                resolvedBlocks = result.blocks
            } catch TranslationClientError.contentFiltered {
                guard !Task.isCancelled else { return .cancelled }
                let canOfflineFallback = TranslationSettingsStore.shared.appleNativeFallbackEnabled
                    && TranslationSettingsStore.shared.hasInstalledAppleOfflinePack
                if canOfflineFallback {
                    if isCurrentPage && self.currentIndex == pageIndex {
                        NativeHUD.showInfo(self.l10n("ocr_fallback_offline", fallback: "已切换本地离线翻译…"))
                    }
                    resolvedBlocks = await self.runAppleOfflineComicFallback(
                        on: sourceImage,
                        targetLanguage: targetLanguage
                    )
                } else {
                    return .failed(error: TranslationClientError.contentFiltered(""), isFatal: false)
                }
            } catch let err as TranslationClientError {
                let isFatal: Bool
                switch err {
                case .unauthorized, .visionUnsupported:
                    isFatal = true
                default:
                    isFatal = false
                }
                return .failed(error: err, isFatal: isFatal)
            } catch {
                return .failed(error: error, isFatal: false)
            }

            guard !Task.isCancelled else { return .cancelled }
            guard !resolvedBlocks.isEmpty else {
                if self.pageTranslationCacheEpoch == expectedCacheEpoch {
                    self.pageTranslationCache[pageIndex] = .noText(
                        targetLanguage: targetLanguage,
                        fromPrefetch: !isCurrentPage
                    )
                }
                return .noText(targetLanguage)
            }

            let analyzeWorker = Task.detached(priority: isCurrentPage ? .userInitiated : .utility) {
                ComicBubbleSurfaceAnalyzer.analyze(blocks: resolvedBlocks, in: sourceImage)
            }
            let renderedBlocks = await withTaskCancellationHandler {
                await analyzeWorker.value
            } onCancel: {
                analyzeWorker.cancel()
            }
            guard !Task.isCancelled else { return .cancelled }

            if self.currentTranslationTargetLanguage == targetLanguage,
               self.pageTranslationCacheEpoch == expectedCacheEpoch {
                self.pageTranslationCache[pageIndex] = .translated(blocks: renderedBlocks, targetLanguage: targetLanguage)
            }
            return .translated(renderedBlocks, targetLanguage)
        }

        inFlightPageTranslationTasks[pageIndex] = InFlightPageTranslationEntry(
            id: taskID,
            targetLanguage: targetLanguage,
            task: task
        )
        return await task.value
    }

    private func presentOCRTranslationError(_ error: Error?) {
        guard let error else {
            NativeHUD.showError(l10n("load_failed", fallback: "加载图片失败"))
            return
        }
        if let err = error as? TranslationClientError {
            let msg: String
            switch err {
            case .contentFiltered:
                msg = l10n("ocr_content_filtered", fallback: "模型拒绝翻译此图片，可安装系统离线语言包继续翻译")
            case .visionUnsupported:
                msg = l10n("ocr_model_vision_unsupported", fallback: "当前模型不支持图片输入")
            case .unauthorized(_, let detail):
                msg = detail.isEmpty ? l10n("translation_error_invalid_key_short", fallback: "API 密钥无效") : detail
            case .rateLimited:
                msg = l10n("translation_error_rate_limited", fallback: "请求过于频繁，请稍后再试")
            case .invalidConfiguration(let detail), .transientNetwork(let detail), .invalidResponse(let detail):
                msg = detail.isEmpty ? l10n("ocr_translate_failed", fallback: "图片翻译失败") : detail
            }
            NativeHUD.showError(msg)
        } else {
            NativeHUD.showError(l10n("ocr_translate_failed", fallback: "图片翻译失败"))
        }
    }

    func handleDidMoveToPage(pageChanged: Bool) {
        guard pageChanged else { return }
        if isAutoTranslateSessionActive && isAutoTranslateOnSwipeEnabled {
            cancelPrefetchAndOutOfWindowTasks(keepCurrentPage: true)
            startOCRTranslationForCurrentPage(userInitiated: false)
        } else {
            clearOCROverlay(endAutoSession: true)
        }
        #if targetEnvironment(macCatalyst)
        syncMacZoomControlFromCurrentPage()
        #endif
        onCurrentPageChanged?(currentIndex)
    }

    private func runAppleOfflineComicFallback(
        on image: UIImage,
        targetLanguage: AppLanguagePolicy
    ) async -> [ImageTranslationBlock] {
        let ocrWorker = Task.detached(priority: .userInitiated) {
            await ComicVisionOCR.recognizeBlocks(in: image)
        }
        let ocrBlocks: [ComicVisionOCR.TextBlock] = await withTaskCancellationHandler {
            await ocrWorker.value
        } onCancel: {
            ocrWorker.cancel()
        }
        guard !ocrBlocks.isEmpty, !Task.isCancelled else { return [] }

        let batchItems = ocrBlocks.map { (id: $0.id, text: $0.originalText) }
        let translatedMap = await AppleNativeTranslationEngine.shared.translateBatch(
            items: batchItems,
            targetLanguage: targetLanguage
        )
        guard !Task.isCancelled else { return [] }

        var blocks: [ImageTranslationBlock] = []
        blocks.reserveCapacity(ocrBlocks.count)
        for ocr in ocrBlocks {
            let translated = translatedMap[ocr.id]?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let translated, !translated.isEmpty else { continue }
            let dir: ImageTextDirection = (targetLanguage.isChinese && ocr.isVertical) ? .vertical : .horizontal
            blocks.append(
                ImageTranslationBlock(
                    id: ocr.id,
                    normalizedRect: ocr.normalizedRect,
                    translatedText: translated,
                    originalText: ocr.originalText,
                    direction: dir,
                    kind: .bubble,
                    scale: .normal
                )
            )
        }
        return blocks
    }

    /// Synchronizes the heart icon when an asynchronous bookmark request confirms or rolls back.
    func syncBookmarkedState(_ bookmarked: Bool) {
        guard isBookmarked != bookmarked else { return }
        isBookmarked = bookmarked
        updateBookmarkAppearance()
    }

    @objc func handleSave() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        PixAPHaptics.impact(.medium)
        callbacks.onSavePage(currentIndex)
    }

    @objc func handleBookmark() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        isBookmarked = callbacks.onToggleBookmark()
        PixAPHaptics.notification(.success)
        updateBookmarkAppearance()
        UIView.animate(springDuration: 0.32, bounce: 0.28) {
            self.bookmarkButton.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
        } completion: { _ in
            UIView.animate(springDuration: 0.28, bounce: 0.2) {
                self.bookmarkButton.transform = .identity
            }
        }
    }

    @objc private func handleBookmarkLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        performPrivateBookmark()
    }

    func performPrivateBookmark() {
        guard !isBlockingInteractionForComicTranslationGuide,
              let onPrivateBookmark = callbacks.onPrivateBookmark else { return }
        isBookmarked = true
        updateBookmarkAppearance()
        UIView.animate(springDuration: 0.32, bounce: 0.28) {
            self.bookmarkButton.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
        } completion: { _ in
            UIView.animate(springDuration: 0.28, bounce: 0.2) {
                self.bookmarkButton.transform = .identity
            }
        }
        onPrivateBookmark()
    }

    @objc private func handleShare() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        callbacks.onSharePage(currentIndex, shareButton)
    }

    @objc private func handleCopyImage() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        if let onCopyPage = callbacks.onCopyPage {
            onCopyPage(currentIndex)
            return
        }
        guard pages.indices.contains(currentIndex) else { return }
        let page = pages[currentIndex]
        if let cached = NativeArtworkImageLoader.shared.cachedOrLocalImage(path: page.originalPath, url: page.originalUrl)
            ?? currentPageController?.currentDisplayedImage {
            UIPasteboard.general.image = cached
            NativeHUD.showSuccess(l10n("image_copied", fallback: "已复制图片"))
            return
        }
        let targetPath = page.originalPath ?? page.previewPath
        let targetUrl = page.originalUrl ?? page.previewUrl
        NativeArtworkImageLoader.shared.loadImage(path: targetPath, url: targetUrl, priority: true) { [weak self] image in
            guard let self else { return }
            if let image {
                UIPasteboard.general.image = image
                NativeHUD.showSuccess(self.l10n("image_copied", fallback: "已复制图片"))
            } else {
                NativeHUD.showError(self.l10n("copy_image_failed", fallback: "复制图片失败"))
            }
        }
    }

    private func handleReverseImageSearch() {
        let idx = currentIndex
        let deliver: (UIImage) -> Void = { [weak self] image in
            guard let self else { return }
            if let onReverseSearchPage = self.callbacks.onReverseSearchPage {
                onReverseSearchPage(idx, image)
                return
            }
            // Fallback when opened without a custom reverse-search callback (e.g. Spotlight articles):
            // preload image into pasteboard and open ReverseImageSearchViewController directly.
            UIPasteboard.general.image = image
            let vc = ReverseImageSearchViewController(initialSource: .pasteboard)
            let nav = UINavigationController(rootViewController: vc)
            if UIDevice.current.isPadOrMac {
                nav.modalPresentationStyle = .formSheet
                nav.preferredContentSize = CGSize(width: 860, height: 680)
            } else {
                nav.modalPresentationStyle = .pageSheet
                if let sheet = nav.sheetPresentationController {
                    sheet.detents = [.large()]
                    sheet.prefersGrabberVisible = true
                }
            }
            self.present(nav, animated: true)
        }

        if let displayed = currentPageController?.currentDisplayedImage {
            deliver(displayed)
            return
        }
        guard pages.indices.contains(idx) else { return }
        let page = pages[idx]
        if let cached = NativeArtworkImageLoader.shared.cachedOrLocalImage(path: page.previewPath, url: page.previewUrl)
            ?? NativeArtworkImageLoader.shared.cachedOrLocalImage(path: page.originalPath, url: page.originalUrl) {
            deliver(cached)
            return
        }
        let targetPath = page.previewPath ?? page.originalPath
        let targetUrl = page.previewUrl ?? page.originalUrl
        NativeArtworkImageLoader.shared.loadImage(path: targetPath, url: targetUrl, priority: true) { [weak self] image in
            guard let self else { return }
            if let image {
                deliver(image)
            } else {
                NativeHUD.showError(self.l10n("load_failed", fallback: "加载图片失败"))
            }
        }
    }

    @objc func handleLeftArrowKey() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        let targetIndex = isMangaRTL ? (currentIndex + 1) : (currentIndex - 1)
        guard let targetVC = makePageController(at: targetIndex) else { return }
        currentPageController?.cancelPendingLoads()
        currentPageController?.resetZoomToMinimum()
        currentIndex = targetIndex
        pageVC.setViewControllers([targetVC], direction: .reverse, animated: !UIAccessibility.isReduceMotionEnabled)
        syncPageScrollEnabledForCurrentZoom()
        updatePageIndicator()
        handleDidMoveToPage(pageChanged: true)
        #if targetEnvironment(macCatalyst)
        syncMacZoomControlFromCurrentPage()
        becomeFirstResponder()
        #endif
    }

    @objc func handleRightArrowKey() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        let targetIndex = isMangaRTL ? (currentIndex - 1) : (currentIndex + 1)
        guard let targetVC = makePageController(at: targetIndex) else { return }
        currentPageController?.cancelPendingLoads()
        currentPageController?.resetZoomToMinimum()
        currentIndex = targetIndex
        pageVC.setViewControllers([targetVC], direction: .forward, animated: !UIAccessibility.isReduceMotionEnabled)
        syncPageScrollEnabledForCurrentZoom()
        updatePageIndicator()
        handleDidMoveToPage(pageChanged: true)
        #if targetEnvironment(macCatalyst)
        syncMacZoomControlFromCurrentPage()
        becomeFirstResponder()
        #endif
    }

    // MARK: - UIPageViewControllerDataSource & Delegate

    func makePageController(at index: Int) -> ZoomableImagePageController? {
        guard pages.indices.contains(index) else { return nil }
        let initialFrame: UIImage? = (isUgoira && index == 0)
            ? (ugoiraPlayer?.currentFrameImage ?? initialUgoiraImage ?? initialUgoiraImages.first)
            : nil
        let vc = ZoomableImagePageController(
            page: pages[index],
            pageIndex: index,
            preferOriginal: preferOriginal,
            isUgoiraMode: isUgoira,
            initialUgoiraFrame: initialFrame
        )
        vc.onSingleTap = { [weak self] in self?.toggleChrome() }
        vc.onContextSave = { [weak self] in self?.handleSave() }
        vc.onContextCopy = { [weak self] in self?.handleCopyImage() }
        vc.onContextReverseSearch = { [weak self] in self?.handleReverseImageSearch() }
        vc.onContextOCRTranslate = { [weak self] in self?.handleToggleOCRTranslation() }
        vc.isOCROverlayActiveProvider = { [weak self] in self?.isOCROverlayActive ?? false }
        vc.isOCRMenuVisibleProvider = { [weak self] in self?.isImageTranslationAvailable ?? false }
        vc.shouldYieldEdgePan = { [weak self] in
            guard let self, let gate = self.zoomEdgeGate, gate.activeEdge != nil else { return false }
            return gate.matchesInwardDirection(in: self.view)
        }
        vc.hasVisualLeftSiblingPage = { [weak self] in
            guard let self, self.pages.count > 1 else { return false }
            return self.isMangaRTL ? (index < self.pages.count - 1) : (index > 0)
        }
        vc.hasVisualRightSiblingPage = { [weak self] in
            guard let self, self.pages.count > 1 else { return false }
            return self.isMangaRTL ? (index > 0) : (index < self.pages.count - 1)
        }
        if isAutoTranslateSessionActive,
           isOCROverlayActive,
           case .translated(let blocks, let lang) = pageTranslationCache[index],
           lang == currentTranslationTargetLanguage {
            vc.setTranslatedBlocks(blocks, targetLanguage: lang, animated: false)
        }
        vc.onHorizontalBoundaryStateChanged = { [weak self] in
            self?.syncPageScrollEnabledForCurrentZoom()
        }
        #if targetEnvironment(macCatalyst)
        vc.onZoomScaleChanged = { [weak self] scale, maxScale in
            self?.syncMacZoomControl(scale: scale, maxScale: maxScale)
        }
        #endif
        vc.onOCROverlayLayoutDidUpdate = { [weak self] in
            self?.syncComicTranslationGuideLayout()
            self?.recheckComicTranslationGuideAfterImageLoad()
        }
        vc.onInteractiveGestureEnded = { [weak self] in
            self?.recheckComicTranslationGuideAfterGestureEnded()
        }
        return vc
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerBefore viewController: UIViewController
    ) -> UIViewController? {
        guard let current = viewController as? ZoomableImagePageController else { return nil }
        // 用户决策：开启「大图查看漫画时向右翻页」后，右滑揭示左侧页面即下一页 (index + 1)。
        let targetIndex = isMangaRTL ? (current.pageIndex + 1) : (current.pageIndex - 1)
        return makePageController(at: targetIndex)
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerAfter viewController: UIViewController
    ) -> UIViewController? {
        guard let current = viewController as? ZoomableImagePageController else { return nil }
        let targetIndex = isMangaRTL ? (current.pageIndex - 1) : (current.pageIndex + 1)
        return makePageController(at: targetIndex)
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        if completed {
            for previous in previousViewControllers {
                if let pageVC = previous as? ZoomableImagePageController {
                    pageVC.evictAfterPageTurn()
                }
            }
        }
        guard completed,
              let current = pageViewController.viewControllers?.first as? ZoomableImagePageController else {
            syncPageScrollEnabledForCurrentZoom()
            return
        }
        syncPageScrollEnabledForCurrentZoom()
        let pageChanged = current.pageIndex != currentIndex
        currentIndex = current.pageIndex
        handleDidMoveToPage(pageChanged: pageChanged)
        updatePageIndicator()
        #if targetEnvironment(macCatalyst)
        syncMacZoomControlFromCurrentPage()
        becomeFirstResponder()
        #endif
        recheckComicTranslationGuideAfterGestureEnded()
    }
}

// MARK: - On-Device Vision OCR & Speech-Bubble Clustering

private final class OCRPassthroughContainerView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

// MARK: - CoreText Typesetting Bubble Renderer

final class ComicTypesetBubbleView: UIView {
    let rendered: ComicRenderedBlock
    let targetLanguage: AppLanguagePolicy
    private var canvasWidth: CGFloat = 390
    private var peekingOriginal = false
    private var cachedFontSize: CGFloat = 13

    var isPeekingOriginal: Bool { peekingOriginal }

    var visualCornerRadius: CGFloat {
        let bgRect = bounds.insetBy(dx: 2.5, dy: 2.5)
        let shortSide = max(0, min(bgRect.width, bgRect.height))
        switch rendered.style {
        case .solidBubble(_, _, _, let isCaption, _):
            return isCaption ? min(8, shortSide * 0.14) : min(26, shortSide * 0.30)
        case .strokedOverArt:
            return min(16, shortSide * 0.32)
        }
    }

    init(rendered: ComicRenderedBlock, targetLanguage: AppLanguagePolicy) {
        self.rendered = rendered
        self.targetLanguage = targetLanguage
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        clipsToBounds = false
        isUserInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = ComicColorMarkupParser.stripTags(rendered.block.translatedText)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let baseScale = window?.screen.scale ?? traitCollection.displayScale
        contentScaleFactor = min(4.0, max(baseScale, 2.0) * 1.5)
    }

    /// Computes the optimal fitted frame (or rotated OBB bounds+center+transform when `abs(angleDeg) >= 6`)
    /// and caches the exact binary-searched font size for crisp CoreText drawing.
    func configureForLayout(rawRect: CGRect, canvasBounds: CGRect) {
        transform = .identity
        canvasWidth = max(120, canvasBounds.width)
        let insetCanvas = canvasBounds.insetBy(dx: 4, dy: 4)
        let isVertical = resolvedIsVertical
        let isTilted = abs(rendered.block.angleDeg) >= 6.0

        let pad: CGFloat = isTilted
            ? max(3, min(7, min(rawRect.width, rawRect.height) * 0.08))
            : max(4, min(9, min(rawRect.width, rawRect.height) * 0.08))
        var candidateFrame = rawRect.insetBy(dx: -pad * 0.45, dy: -pad * 0.45)
        if !isTilted {
            candidateFrame = clampRect(candidateFrame, inside: insetCanvas)
        } else {
            candidateFrame = CGRect(
                x: rawRect.midX - max(24, candidateFrame.width) * 0.5,
                y: rawRect.midY - max(20, candidateFrame.height) * 0.5,
                width: min(insetCanvas.width, max(24, candidateFrame.width)),
                height: min(insetCanvas.height, max(20, candidateFrame.height))
            )
        }

        let minFont = minimumFontSize(for: canvasWidth)
        let maxFont = maximumFontSize(for: canvasWidth, boxSize: candidateFrame.size, isVertical: isVertical)
        let textInset = textInsetForBox(candidateFrame.size)

        func applyGeometry(_ targetRect: CGRect, font: CGFloat) {
            cachedFontSize = font
            if isTilted {
                let sz = CGSize(width: ceil(targetRect.width), height: ceil(targetRect.height))
                bounds = CGRect(origin: .zero, size: sz)
                center = CGPoint(x: round(targetRect.midX), y: round(targetRect.midY))
                transform = CGAffineTransform(rotationAngle: CGFloat(rendered.block.angleDeg * .pi / 180.0))
            } else {
                transform = .identity
                frame = integralRect(targetRect)
            }
            setNeedsDisplay()
        }

        if let fitted = binarySearchFontSize(
            in: candidateFrame.insetBy(dx: textInset.width, dy: textInset.height).size,
            minFont: minFont,
            maxFont: maxFont,
            isVertical: isVertical
        ) {
            applyGeometry(candidateFrame, font: fitted)
            return
        }

        // Expand slightly around center (up to +32%) so longer translations never clip or ellipsis-truncate.
        let expansionSteps: [CGFloat] = [1.14, 1.28, 1.44]
        var bestFrame = candidateFrame
        var bestFont = max(7.5, minFont * 0.86)
        for factor in expansionSteps {
            let expandedW = isVertical ? candidateFrame.width * factor : candidateFrame.width * min(factor * 1.08, 1.55)
            let expandedH = isVertical ? candidateFrame.height * min(factor * 1.06, 1.50) : candidateFrame.height * factor
            let rawExpanded = CGRect(
                x: rawRect.midX - expandedW * 0.5,
                y: rawRect.midY - expandedH * 0.5,
                width: min(insetCanvas.width, expandedW),
                height: min(insetCanvas.height, expandedH)
            )
            let expanded = isTilted ? rawExpanded : clampRect(rawExpanded, inside: insetCanvas)
            let expInset = textInsetForBox(expanded.size)
            let expMax = maximumFontSize(for: canvasWidth, boxSize: expanded.size, isVertical: isVertical)
            if let fitted = binarySearchFontSize(
                in: expanded.insetBy(dx: expInset.width, dy: expInset.height).size,
                minFont: max(7.5, minFont * 0.85),
                maxFont: expMax,
                isVertical: isVertical
            ) {
                bestFrame = expanded
                bestFont = fitted
                break
            }
            bestFrame = expanded
        }

        applyGeometry(bestFrame, font: bestFont)
    }

    private var resolvedIsVertical: Bool {
        rendered.block.direction == .vertical && targetLanguage.isChinese && abs(rendered.block.angleDeg) < 6.0
    }

    private lazy var typesetSegments: [ComicTextSegment] = {
        let raw = rendered.block.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = ComicColorMarkupParser.parse(raw).segments
        let stripNewlines = resolvedIsVertical && rendered.block.kind == .bubble
        var out: [ComicTextSegment] = []
        out.reserveCapacity(parsed.count)
        for seg in parsed {
            var s = seg.text
            if stripNewlines && s.contains("\n") {
                s = s
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined()
            }
            if resolvedIsVertical {
                s = Self.normalizeVerticalPunctuation(s)
            }
            if !s.isEmpty {
                out.append(ComicTextSegment(text: s, color: seg.color))
            }
        }
        return out
    }()

    private lazy var typesetText: String = {
        typesetSegments.map(\.text).joined()
    }()

    private static func normalizeVerticalPunctuation(_ text: String) -> String {
        text
            .replacingOccurrences(of: "...", with: "︙")
            .replacingOccurrences(of: "…", with: "︙")
            .replacingOccurrences(of: "⋯", with: "︙")
            .replacingOccurrences(of: "‥", with: "︰")
            .replacingOccurrences(of: "--", with: "︱︱")
            .replacingOccurrences(of: "—", with: "︱")
            .replacingOccurrences(of: "―", with: "︱")
            .replacingOccurrences(of: "(", with: "︵")
            .replacingOccurrences(of: "（", with: "︵")
            .replacingOccurrences(of: ")", with: "︶")
            .replacingOccurrences(of: "）", with: "︶")
            .replacingOccurrences(of: "[", with: "﹁")
            .replacingOccurrences(of: "「", with: "﹁")
            .replacingOccurrences(of: "“", with: "﹁")
            .replacingOccurrences(of: "]", with: "﹂")
            .replacingOccurrences(of: "」", with: "﹂")
            .replacingOccurrences(of: "”", with: "﹂")
            .replacingOccurrences(of: "『", with: "﹃")
            .replacingOccurrences(of: "』", with: "﹄")
            .replacingOccurrences(of: "《", with: "︽")
            .replacingOccurrences(of: "》", with: "︾")
            .replacingOccurrences(of: "!", with: "！")
            .replacingOccurrences(of: "?", with: "？")
            .replacingOccurrences(of: "~", with: "〜")
            .replacingOccurrences(of: ":", with: "：")
            .replacingOccurrences(of: ",", with: "，")
    }

    private static let trailingPunctuationSet = CharacterSet(charactersIn: "！？。、，…︙︰—︱―～〜·!?.,︶﹂﹄︾")

    private func minimumFontSize(for width: CGFloat) -> CGFloat {
        max(7.8, min(10.8, width * 0.020))
    }

    private func maximumFontSize(for width: CGFloat, boxSize: CGSize, isVertical: Bool) -> CGFloat {
        let scaleFactor: CGFloat
        switch rendered.block.scale {
        case .small: scaleFactor = 0.036
        case .normal: scaleFactor = 0.048
        case .large: scaleFactor = 0.072
        }
        let canvasCap = width * scaleFactor
        let shortEdge = max(12, min(boxSize.width, boxSize.height))
        let boxCap = isVertical ? shortEdge * 0.68 : shortEdge * 0.66
        return max(minimumFontSize(for: width), min(canvasCap, boxCap, 34))
    }

    private func textInsetForBox(_ size: CGSize) -> CGSize {
        let dx = min(7, max(2.5, size.width * 0.055))
        let dy = min(7, max(2.5, size.height * 0.055))
        return CGSize(width: dx, height: dy)
    }

    private func clampRect(_ rect: CGRect, inside bounds: CGRect) -> CGRect {
        let w = min(bounds.width, max(24, rect.width))
        let h = min(bounds.height, max(20, rect.height))
        let x = min(max(bounds.minX, rect.minX), bounds.maxX - w)
        let y = min(max(bounds.minY, rect.minY), bounds.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func integralRect(_ rect: CGRect) -> CGRect {
        CGRect(x: round(rect.minX), y: round(rect.minY), width: ceil(rect.width), height: ceil(rect.height))
    }

    private func resolveFont(size: CGFloat, isVertical: Bool) -> UIFont {
        let isHeavy = rendered.block.scale == .large || rendered.block.kind == .sfx
        if targetLanguage == .zhCN {
            let name = isHeavy ? "PingFangSC-Semibold" : "PingFangSC-Medium"
            if let f = UIFont(name: name, size: size) { return f }
        } else if targetLanguage == .zhTW {
            let name = isHeavy ? "PingFangTC-Semibold" : "PingFangTC-Medium"
            if let f = UIFont(name: name, size: size) { return f }
        } else if isVertical {
            if let f = UIFont(name: "PingFangSC-Medium", size: size) { return f }
        }
        return .systemFont(ofSize: size, weight: isHeavy ? .bold : .semibold)
    }

    private func makeAttributedString(
        fontSize: CGFloat,
        textColor: UIColor,
        strokeColor: UIColor?,
        strokeWidth: CGFloat,
        isVertical: Bool,
        applyInlineColors: Bool = true
    ) -> NSAttributedString {
        let font = resolveFont(size: fontSize, isVertical: isVertical)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = max(1.2, fontSize * 0.14)
        paragraph.lineBreakMode = isVertical ? .byCharWrapping : .byWordWrapping

        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor.cgColor,
        ]
        if isVertical {
            baseAttrs[NSAttributedString.Key(kCTVerticalFormsAttributeName as String)] = NSNumber(value: true)
        }
        if let strokeColor, strokeWidth > 0 {
            baseAttrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = strokeColor.cgColor
            baseAttrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = strokeWidth
        }

        let segments = typesetSegments
        guard applyInlineColors, segments.contains(where: { $0.color != nil }) else {
            return NSAttributedString(string: segments.map(\.text).joined(), attributes: baseAttrs)
        }

        let onLightBg = rendered.style.backgroundLuminance > 0.50
        let result = NSMutableAttributedString()
        for seg in segments {
            var segAttrs = baseAttrs
            if let inlineColor = seg.color {
                let rgb = inlineColor.resolvedRGB(onLightBackground: onLightBg)
                let segUIColor = UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
                segAttrs[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = segUIColor.cgColor
            }
            result.append(NSAttributedString(string: seg.text, attributes: segAttrs))
        }
        return result
    }

    private func makeCTFrame(
        attributed: NSAttributedString,
        ctRect: CGRect,
        isVertical: Bool
    ) -> CTFrame {
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: ctRect, transform: nil)
        let frameAttrs: CFDictionary? = isVertical
            ? ([kCTFrameProgressionAttributeName: CTFrameProgression.rightToLeft.rawValue as CFNumber] as CFDictionary)
            : nil
        return CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, frameAttrs)
    }

    private func fitsCompletely(
        fontSize: CGFloat,
        in size: CGSize,
        isVertical: Bool,
        checkOrphanPunctuation: Bool = false
    ) -> Bool {
        guard size.width > 6, size.height > 6 else { return false }
        let attr = makeAttributedString(
            fontSize: fontSize,
            textColor: .black,
            strokeColor: nil,
            strokeWidth: 0,
            isVertical: isVertical
        )
        guard attr.length > 0 else { return true }
        let frame = makeCTFrame(
            attributed: attr,
            ctRect: CGRect(origin: .zero, size: size),
            isVertical: isVertical
        )
        let visible = CTFrameGetVisibleStringRange(frame)
        guard visible.length >= attr.length else { return false }
        if checkOrphanPunctuation && isVertical {
            let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
            if lines.count >= 2 {
                let nsText = typesetText as NSString
                for line in lines {
                    let rng = CTLineGetStringRange(line)
                    if rng.length > 0 && rng.length <= 2 && rng.location + rng.length <= nsText.length {
                        let colText = nsText.substring(with: NSRange(location: rng.location, length: rng.length))
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !colText.isEmpty && colText.unicodeScalars.allSatisfy({ Self.trailingPunctuationSet.contains($0) }) {
                            return false
                        }
                    }
                }
            }
        }
        return true
    }

    private func binarySearchFontSize(
        in size: CGSize,
        minFont: CGFloat,
        maxFont: CGFloat,
        isVertical: Bool
    ) -> CGFloat? {
        guard fitsCompletely(fontSize: minFont, in: size, isVertical: isVertical) else {
            return nil
        }
        var lo = minFont
        var hi = max(minFont, maxFont)
        var best = minFont
        for _ in 0..<10 {
            let mid = (lo + hi) * 0.5
            if fitsCompletely(fontSize: mid, in: size, isVertical: isVertical) {
                best = mid
                lo = mid
            } else {
                hi = mid
            }
        }
        // Monotonic-safe anti-orphan-punctuation polish: if the largest fitting vertical font pushes
        // a lone trailing `！`/`…`/`。` onto an extra column, step down gently until balanced.
        if isVertical && !fitsCompletely(fontSize: best, in: size, isVertical: true, checkOrphanPunctuation: true) {
            var candidate = best
            for _ in 0..<10 {
                candidate -= 0.75
                if candidate < minFont { break }
                if fitsCompletely(fontSize: candidate, in: size, isVertical: true, checkOrphanPunctuation: true) {
                    return candidate
                }
            }
        }
        return best
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 4, bounds.height > 4 else { return }

        if peekingOriginal {
            // Subtle dashed frame lets the user tap back to translated typesetting while viewing original art clearly.
            let outlineRect = bounds.insetBy(dx: 2, dy: 2)
            let corner = min(10, min(outlineRect.width, outlineRect.height) * 0.22)
            let path = UIBezierPath(roundedRect: outlineRect, cornerRadius: corner)
            UIColor.black.withAlphaComponent(0.14).setFill()
            path.fill()
            ctx.saveGState()
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            UIColor.systemCyan.withAlphaComponent(0.85).setStroke()
            path.lineWidth = 1.25
            path.stroke()
            ctx.restoreGState()
            return
        }

        // 1. Local feathered background erasure / subtle art scrim
        let bgInset: CGFloat = 2.5
        let bgRect = bounds.insetBy(dx: bgInset, dy: bgInset)
        switch rendered.style {
        case .solidBubble(let fillTop, let fillBottom, _, let isCaption, let alpha):
            let topColor = fillTop.uiColor.withAlphaComponent(alpha)
            let botColor = fillBottom.uiColor.withAlphaComponent(alpha)
            let radius = isCaption
                ? min(8, min(bgRect.width, bgRect.height) * 0.14)
                : min(26, min(bgRect.width, bgRect.height) * 0.30)
            let path = UIBezierPath(roundedRect: bgRect, cornerRadius: radius)
            let isGradient = abs(fillTop.r - fillBottom.r) > 0.015
                || abs(fillTop.g - fillBottom.g) > 0.015
                || abs(fillTop.b - fillBottom.b) > 0.015
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: isCaption ? 2.5 : 3.5, color: topColor.cgColor)
            topColor.setFill()
            path.fill()
            ctx.restoreGState()
            if isGradient,
               let grad = CGGradient(
                   colorsSpace: CGColorSpaceCreateDeviceRGB(),
                   colors: [topColor.cgColor, botColor.cgColor] as CFArray,
                   locations: [0.0, 1.0]
               ) {
                ctx.saveGState()
                path.addClip()
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: bgRect.midX, y: bgRect.minY),
                    end: CGPoint(x: bgRect.midX, y: bgRect.maxY),
                    options: []
                )
                ctx.restoreGState()
            }
        case .strokedOverArt(let scrim, _, _):
            let scrimAlpha: CGFloat = rendered.block.kind == .sfx ? 0.74 : 0.85
            let scrimColor = scrim.uiColor.withAlphaComponent(scrimAlpha)
            let radius = min(16, min(bgRect.width, bgRect.height) * 0.32)
            let path = UIBezierPath(roundedRect: bgRect, cornerRadius: radius)
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 5.0, color: scrimColor.cgColor)
            scrimColor.setFill()
            path.fill()
            ctx.restoreGState()
        }

        // 2. CoreText vertical RTL or horizontal centered typesetting
        let isVertical = resolvedIsVertical
        let inset = textInsetForBox(bounds.size)
        let uiTextRect = bounds.insetBy(dx: inset.width, dy: inset.height)
        guard uiTextRect.width > 4, uiTextRect.height > 4 else { return }

        let ctRect = CGRect(
            x: uiTextRect.minX,
            y: bounds.height - uiTextRect.maxY,
            width: uiTextRect.width,
            height: uiTextRect.height
        )

        let textColor: UIColor
        let outlineColor: UIColor?
        switch rendered.style {
        case .solidBubble(_, _, let text, _, _):
            textColor = text.uiColor
            outlineColor = nil
        case .strokedOverArt(_, let text, let stroke):
            textColor = text.uiColor
            outlineColor = stroke.uiColor
        }

        let fillAttr = makeAttributedString(
            fontSize: cachedFontSize,
            textColor: textColor,
            strokeColor: nil,
            strokeWidth: 0,
            isVertical: isVertical
        )
        let fillFrame = makeCTFrame(attributed: fillAttr, ctRect: ctRect, isVertical: isVertical)
        let shift = centeringOffset(for: fillFrame, in: ctRect, fontSize: cachedFontSize, isVertical: isVertical)

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.translateBy(x: shift.x, y: shift.y)

        if let outlineColor {
            // Dual-pass outer stroke + crisp inner fill (strokeWidth is % of font size; inner half is covered by fill)
            let strokeAttr = makeAttributedString(
                fontSize: cachedFontSize,
                textColor: textColor,
                strokeColor: outlineColor,
                strokeWidth: 18.0,
                isVertical: isVertical
            )
            let strokeFrame = makeCTFrame(attributed: strokeAttr, ctRect: ctRect, isVertical: isVertical)
            ctx.setLineJoin(.round)
            CTFrameDraw(strokeFrame, ctx)
        }

        CTFrameDraw(fillFrame, ctx)
        ctx.restoreGState()
    }

    private func centeringOffset(
        for frame: CTFrame,
        in ctRect: CGRect,
        fontSize: CGFloat,
        isVertical: Bool
    ) -> CGPoint {
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        guard !lines.isEmpty else { return .zero }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), &origins)

        if isVertical {
            var colMinX = CGFloat.greatestFiniteMagnitude
            var colMaxX = -CGFloat.greatestFiniteMagnitude
            for (idx, line) in lines.enumerated() {
                var asc: CGFloat = 0
                var desc: CGFloat = 0
                var lead: CGFloat = 0
                CTLineGetTypographicBounds(line, &asc, &desc, &lead)
                // In right-to-left vertical progression, ascent extends toward +X and descent toward -X.
                colMinX = min(colMinX, origins[idx].x - desc)
                colMaxX = max(colMaxX, origins[idx].x + asc)
            }
            guard colMinX.isFinite, colMaxX.isFinite else { return .zero }
            let usedMidX = (colMinX + colMaxX) * 0.5
            let targetMidX = ctRect.width * 0.5
            return CGPoint(x: targetMidX - usedMidX, y: 0)
        } else {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(lines[0], &ascent, &descent, &leading)
            let topY = origins[0].y + ascent

            var lastAscent: CGFloat = 0
            var lastDescent: CGFloat = 0
            var lastLeading: CGFloat = 0
            CTLineGetTypographicBounds(lines[lines.count - 1], &lastAscent, &lastDescent, &lastLeading)
            let bottomY = origins[lines.count - 1].y - lastDescent

            let usedMidY = (topY + bottomY) * 0.5
            let targetMidY = ctRect.height * 0.5
            return CGPoint(x: 0, y: targetMidY - usedMidY)
        }
    }

    func setPeekingOriginal(_ peeking: Bool, animated: Bool) {
        guard peekingOriginal != peeking else { return }
        peekingOriginal = peeking
        accessibilityLabel = peekingOriginal
            ? (rendered.block.originalText.isEmpty ? ComicColorMarkupParser.stripTags(rendered.block.translatedText) : rendered.block.originalText)
            : ComicColorMarkupParser.stripTags(rendered.block.translatedText)
        if animated && window != nil && !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: 0.16, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.setNeedsDisplay()
            }
        } else {
            setNeedsDisplay()
        }
    }

    @objc private func handleTap() {
        PixAPHaptics.selection()
        setPeekingOriginal(!peekingOriginal, animated: true)
    }
}

// MARK: - Single Zoomable Page

final class ZoomableImageScrollView: UIScrollView {
    private static let boundaryTolerance: CGFloat = 8.0

    var shouldYieldEdgePan: (() -> Bool)?
    /// Returns `true` ONLY when already flush against the left/right edge of a zoomed image and
    /// swiping horizontally toward an existing sibling page, handing control directly to `UIPageViewController`.
    var shouldYieldBoundaryPageTurn: ((_ dx: CGFloat, _ atLeftBoundary: Bool, _ atRightBoundary: Bool) -> Bool)?

    func isFlushAtAnySiblingBoundary() -> Bool {
        if contentSize.width <= bounds.width + 1 {
            return shouldYieldBoundaryPageTurn?(1, true, true) == true
                || shouldYieldBoundaryPageTurn?(-1, true, true) == true
        }
        let minX = -adjustedContentInset.left
        let maxX = max(minX, contentSize.width - bounds.width + adjustedContentInset.right)
        let atLeft = contentOffset.x <= minX + Self.boundaryTolerance
        let atRight = contentOffset.x >= maxX - Self.boundaryTolerance
        if atLeft, shouldYieldBoundaryPageTurn?(1, true, false) == true { return true }
        if atRight, shouldYieldBoundaryPageTurn?(-1, false, true) == true { return true }
        return false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // When already flush at a sibling-page boundary and residual deceleration is still active
        // (e.g. vertical glide or clamped horizontal inertia), halt deceleration BEFORE UIKit's
        // pan recognizer probes `gestureRecognizerShouldBegin` with `(0, 0)` on touch-down so the
        // recognizer waits for real thumb direction instead of immediately failing the outer pager.
        if isDecelerating, zoomScale > minimumZoomScale + 0.02, isFlushAtAnySiblingBoundary() {
            let minX = -adjustedContentInset.left
            let maxX = max(minX, contentSize.width - bounds.width + adjustedContentInset.right)
            let minY = -adjustedContentInset.top
            let maxY = max(minY, contentSize.height - bounds.height + adjustedContentInset.bottom)
            let clamped = CGPoint(
                x: min(max(contentOffset.x, minX), maxX),
                y: min(max(contentOffset.y, minY), maxY)
            )
            setContentOffset(clamped, animated: false)
        }
        super.touchesBegan(touches, with: event)
    }

    // 用户决策：大图放大状态保留原生丝滑惯性与纵向回弹；未缩放态禁用内层平移手势、放大小图画面中段暂停外层翻页滚动，
    // 仅在最小缩放态、画面宽度不超屏或已贴紧左/右图片边界且存在相邻页时开启外层翻页并让位给翻页器，
    // 既杜绝 `require(toFail:)` 吃掉轻滑速度导致难以翻页，也杜绝放大中段快滑露出侧边黑边。
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            if zoomScale <= minimumZoomScale + 0.02 {
                return false
            }
            if shouldYieldEdgePan?() == true {
                return false
            }
            let tr = panGestureRecognizer.translation(in: self)
            let vel = panGestureRecognizer.velocity(in: self)
            // Prefer cumulative touch displacement (`tr`) over instantaneous frame velocity (`vel`)
            // once the finger has moved >1pt so touch-down finger-pad roll cannot skew the swipe angle.
            let useTr = abs(tr.x) > 1 || abs(tr.y) > 1
            let dx = useTr ? tr.x : vel.x
            let dy = useTr ? tr.y : vel.y

            if abs(dx) < 0.5 && abs(dy) < 0.5 {
                if isDecelerating && isFlushAtAnySiblingBoundary() {
                    return false
                }
                return super.gestureRecognizerShouldBegin(gestureRecognizer)
            }

            // At a sibling-page boundary, accept natural diagonal thumb arcs (`|dx| >= 0.55 * |dy|`,
            // roughly ±61° from horizontal) while keeping pure vertical scrolling intact; inside the
            // interior of the image, never yield so 360° zoomed panning stays uninterrupted.
            let isNaturalHorizontalSwipe = abs(dx) > 1.0 && abs(dx) >= abs(dy) * 0.55
            if isNaturalHorizontalSwipe {
                if contentSize.width <= bounds.width + 1 {
                    if shouldYieldBoundaryPageTurn?(dx, true, true) == true {
                        return false
                    }
                    return super.gestureRecognizerShouldBegin(gestureRecognizer)
                }
                let minX = -adjustedContentInset.left
                let maxX = max(minX, contentSize.width - bounds.width + adjustedContentInset.right)
                let atLeftBoundary = contentOffset.x <= minX + Self.boundaryTolerance
                let atRightBoundary = contentOffset.x >= maxX - Self.boundaryTolerance
                if shouldYieldBoundaryPageTurn?(dx, atLeftBoundary, atRightBoundary) == true {
                    if isDecelerating {
                        let clampedX = min(max(contentOffset.x, minX), maxX)
                        setContentOffset(CGPoint(x: clampedX, y: contentOffset.y), animated: false)
                    }
                    return false
                }
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

final class ZoomableImagePageController: UIViewController,
    UIScrollViewDelegate,
    UIGestureRecognizerDelegate,
    UIContextMenuInteractionDelegate {
    let pageIndex: Int
    private let page: ArtworkDetailPayload.PageImage
    private var preferOriginal: Bool
    private let isUgoiraMode: Bool
    private var initialUgoiraFrame: UIImage?
    var onSingleTap: (() -> Void)?
    var onContextSave: (() -> Void)?
    var onContextCopy: (() -> Void)?
    var onContextReverseSearch: (() -> Void)?
    var onContextOCRTranslate: (() -> Void)?
    var isOCROverlayActiveProvider: (() -> Bool)?
    var isOCRMenuVisibleProvider: (() -> Bool)?
    var shouldYieldEdgePan: (() -> Bool)?
    var hasVisualLeftSiblingPage: (() -> Bool)?
    var hasVisualRightSiblingPage: (() -> Bool)?
    var onHorizontalBoundaryStateChanged: (() -> Void)?
    var onZoomScaleChanged: ((CGFloat, CGFloat) -> Void)?
    var onOCROverlayLayoutDidUpdate: (() -> Void)?
    var onInteractiveGestureEnded: (() -> Void)?

    let scrollView = ZoomableImageScrollView()
    let imageView = UIImageView()
    private let ocrOverlayContainer = OCRPassthroughContainerView()
    private var typesetBubbleViews: [ComicTypesetBubbleView] = []
    private var singleTapGesture: UITapGestureRecognizer?
    private var doubleTapGesture: UITapGestureRecognizer?
    #if targetEnvironment(macCatalyst)
    var macDragPanGesture: UIPanGestureRecognizer?
    var macDragInitialOffset: CGPoint = .zero
    #endif
    var isInteractionLockedForGuide = false
    // 用户决策：大图查看器加载进度条显示真实字节下载进度（并在获取到 Content-Length 后呈现精确百分比）。
    private let progressContainer = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let progressStack = UIStackView()
    private let progressBar = NonLinearHorizontalProgressBar(style: .viewer)
    private let progressPercentLabel = UILabel()
    private var progressCenterYConstraint: NSLayoutConstraint!
    private var progressBottomConstraint: NSLayoutConstraint!
    private var isShowingProgress = false
    private var imageToken: UUID?
    private var fallbackToken: UUID?
    private var fullResToken: UUID?
    private var downgradeToken: UUID?
    private var loadGeneration: UInt64 = 0
    private var hasTargetImage = false
    private var hasFullResolutionImage = false
    private var hasUgoiraFrame = false
    var baseFittedSize: CGSize = .zero
    private var lastLayoutBoundsSize: CGSize = .zero
    var needsLayoutToFitOnZoomReset = false
    private var lastReportedCanTurnPage: Bool?

    var isZoomedIn: Bool { scrollView.zoomScale > 1.05 }
    var isAtMinimumZoom: Bool { scrollView.zoomScale <= scrollView.minimumZoomScale + 0.02 }
    var isUserActivelyInteracting: Bool {
        isViewLoaded && (scrollView.isTracking || scrollView.isDragging || scrollView.isZooming || scrollView.isDecelerating)
    }
    var canTurnPageHorizontally: Bool {
        guard isViewLoaded else { return true }
        if isInteractionLockedForGuide { return false }
        if isAtMinimumZoom { return true }
        return scrollView.isFlushAtAnySiblingBoundary()
    }
    var currentDisplayedImage: UIImage? { imageView.image }
    /// Returns the loaded screen-native/full-res bitmap for OCR/VLM translation, or `nil` if only
    /// an interim low-res preview thumbnail is currently visible.
    var currentOCRSourceImage: UIImage? { hasTargetImage ? imageView.image : nil }

    init(
        page: ArtworkDetailPayload.PageImage,
        pageIndex: Int,
        preferOriginal: Bool,
        isUgoiraMode: Bool = false,
        initialUgoiraFrame: UIImage? = nil
    ) {
        self.page = page
        self.pageIndex = pageIndex
        self.preferOriginal = preferOriginal
        self.isUgoiraMode = isUgoiraMode
        self.initialUgoiraFrame = initialUgoiraFrame
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NativeArtworkImageLoader.shared.cancel(imageToken)
        NativeArtworkImageLoader.shared.cancel(fallbackToken)
        NativeArtworkImageLoader.shared.cancel(fullResToken)
        NativeArtworkImageLoader.shared.cancel(downgradeToken)
    }

    func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.shouldYieldEdgePan = { [weak self] in
            self?.shouldYieldEdgePan?() ?? false
        }
        scrollView.shouldYieldBoundaryPageTurn = { [weak self] dx, atLeft, atRight in
            guard let self else { return false }
            if dx > 0, atLeft {
                return self.hasVisualLeftSiblingPage?() ?? false
            }
            if dx < 0, atRight {
                return self.hasVisualRightSiblingPage?() ?? false
            }
            return false
        }
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 4.0
        scrollView.bounces = true
        scrollView.bouncesZoom = true
        scrollView.decelerationRate = .normal
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.panGestureRecognizer.isEnabled = false
        #if targetEnvironment(macCatalyst)
        installMacDragPanGesture()
        #endif
        view.addSubview(scrollView)

        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = true
        let directLP = UILongPressGestureRecognizer(target: self, action: #selector(handleDirectDownloadLongPress(_:)))
        directLP.minimumPressDuration = 0.45
        directLP.delegate = DirectDownloadLongPressGate.shared
        imageView.addGestureRecognizer(directLP)
        imageView.addInteraction(UIContextMenuInteraction(delegate: self))
        scrollView.addSubview(imageView)

        ocrOverlayContainer.frame = imageView.bounds
        ocrOverlayContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        ocrOverlayContainer.backgroundColor = .clear
        ocrOverlayContainer.clipsToBounds = true
        ocrOverlayContainer.isHidden = true
        imageView.addSubview(ocrOverlayContainer)

        progressContainer.translatesAutoresizingMaskIntoConstraints = false
        progressContainer.overrideUserInterfaceStyle = .dark
        progressContainer.cornerConfiguration = .capsule()
        progressContainer.isUserInteractionEnabled = false
        progressContainer.isHidden = true
        view.addSubview(progressContainer)

        progressStack.axis = .horizontal
        progressStack.alignment = .center
        progressStack.spacing = 8
        progressStack.translatesAutoresizingMaskIntoConstraints = false
        progressContainer.contentView.addSubview(progressStack)

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.isHidden = false

        progressPercentLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        progressPercentLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        progressPercentLabel.textAlignment = .right
        progressPercentLabel.isHidden = true
        progressPercentLabel.setContentHuggingPriority(.required, for: .horizontal)
        progressPercentLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        progressStack.addArrangedSubview(progressBar)
        progressStack.addArrangedSubview(progressPercentLabel)

        progressCenterYConstraint = progressContainer.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        progressBottomConstraint = progressContainer.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor,
            constant: -78
        )
        progressBottomConstraint.isActive = false

        NSLayoutConstraint.activate([
            progressContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            progressCenterYConstraint,

            progressStack.topAnchor.constraint(equalTo: progressContainer.contentView.topAnchor, constant: 7),
            progressStack.bottomAnchor.constraint(equalTo: progressContainer.contentView.bottomAnchor, constant: -7),
            progressStack.leadingAnchor.constraint(equalTo: progressContainer.contentView.leadingAnchor, constant: 12),
            progressStack.trailingAnchor.constraint(equalTo: progressContainer.contentView.trailingAnchor, constant: -12),

            progressBar.widthAnchor.constraint(equalToConstant: 112),
            progressBar.heightAnchor.constraint(equalToConstant: 3.5),
        ])

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        scrollView.addGestureRecognizer(doubleTap)
        doubleTapGesture = doubleTap

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.delegate = self
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)
        singleTapGesture = singleTap

        if isInteractionLockedForGuide {
            scrollView.isScrollEnabled = false
            scrollView.pinchGestureRecognizer?.isEnabled = false
            doubleTap.isEnabled = false
            singleTap.isEnabled = false
            #if targetEnvironment(macCatalyst)
            macDragPanGesture?.isEnabled = false
            #endif
        }

        if let initialFrame = initialUgoiraFrame {
            hasUgoiraFrame = true
            hasTargetImage = true
            imageView.image = initialFrame
            layoutImageToFit()
        } else if isUgoiraMode {
            // Ugoira mode: skip duplicate full-original download & progressContainer (which would
            // overlap `ugoiraBar`). Seed immediately from cached preview or load a silent preview cover.
            if let preview = NativeArtworkImageLoader.shared.cachedBestAvailableImage(path: page.previewPath, url: page.previewUrl)
                ?? NativeArtworkImageLoader.shared.cachedBestAvailableImage(path: page.lowPreviewPath, url: page.lowPreviewUrl)
                ?? NativeArtworkImageLoader.shared.cachedBestAvailableImage(path: page.originalPath, url: page.originalUrl) {
                imageView.image = preview
                layoutImageToFit()
            } else {
                loadSilentUgoiraCoverPreview()
            }
        } else {
            loadImage()
        }
        if let pending = pendingTranslatedBlocks {
            pendingTranslatedBlocks = nil
            setTranslatedBlocks(pending.blocks, targetLanguage: pending.targetLanguage, animated: false)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !isUgoiraMode && !hasTargetImage && !hasUgoiraFrame && imageToken == nil {
            loadImage()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        cancelPendingLoads()
    }

    func cancelPendingLoads() {
        loadGeneration &+= 1
        NativeArtworkImageLoader.shared.cancel(imageToken)
        NativeArtworkImageLoader.shared.cancel(fallbackToken)
        NativeArtworkImageLoader.shared.cancel(fullResToken)
        NativeArtworkImageLoader.shared.cancel(downgradeToken)
        imageToken = nil
        fallbackToken = nil
        fullResToken = nil
        downgradeToken = nil
    }

    /// Releases off-screen decoded bitmaps once a page swipe completes so sibling pages in
    /// `UIPageViewController` never pin 3 full-resolution bitmaps simultaneously.
    /// `viewWillAppear` re-hydrates instantly from `NSCache` if the user swipes back.
    func evictAfterPageTurn() {
        cancelPendingLoads()
        resetZoomToMinimum()
        guard !isUgoiraMode, !hasUgoiraFrame else { return }
        imageView.image = nil
        hasTargetImage = false
        hasFullResolutionImage = false
    }

    /// Under memory pressure while sitting unzoomed at 1.0x, downgrades a giant full-res
    /// bitmap back to the crisp screen-native display bucket (strictly matching downsampled bucket,
    /// re-decoding from local disk off-main if `NSCache` was cleared, and only updating state once replaced).
    func downgradeToScreenResolutionIfUnzoomed() {
        guard !isUgoiraMode, !hasUgoiraFrame, isAtMinimumZoom else { return }
        // Cancel any in-flight full-res upgrade first even if `hasFullResolutionImage` is still false
        // so a late full-res decode never lands while sitting at 1.0x under memory pressure.
        NativeArtworkImageLoader.shared.cancel(fullResToken)
        fullResToken = nil
        guard hasFullResolutionImage else { return }
        let displayMaxPx = unzoomedDisplayMaxPixelDimension()
        if let current = imageView.image {
            let curMaxPx = max(current.size.width * current.scale, current.size.height * current.scale)
            // Source asset itself is already <= screen-native display bucket; nothing to downgrade.
            if curMaxPx <= displayMaxPx + 16 {
                return
            }
        }
        NativeArtworkImageLoader.shared.cancel(downgradeToken)
        downgradeToken = nil

        let targetPath = preferOriginal ? (page.originalPath ?? page.previewPath) : (page.previewPath ?? page.originalPath)
        let targetUrl = preferOriginal ? (page.originalUrl ?? page.previewUrl) : (page.previewUrl ?? page.originalUrl)
        if let screenFit = NativeArtworkImageLoader.shared.cachedExactDownsampledImage(
            path: targetPath,
            url: targetUrl,
            maxPixelDimension: displayMaxPx
        ) {
            if let current = imageView.image {
                let curMaxPx = max(current.size.width * current.scale, current.size.height * current.scale)
                let nextMaxPx = max(screenFit.size.width * screenFit.scale, screenFit.size.height * screenFit.scale)
                guard nextMaxPx < curMaxPx - 16 else { return }
            }
            imageView.image = screenFit
            hasFullResolutionImage = false
            return
        }

        let gen = loadGeneration
        downgradeToken = NativeArtworkImageLoader.shared.loadLocalDownsampledImage(
            path: targetPath,
            url: targetUrl,
            maxPixelDimension: displayMaxPx
        ) { [weak self] downsampled in
            guard let self, self.loadGeneration == gen else { return }
            self.downgradeToken = nil
            guard !self.hasUgoiraFrame,
                  self.isAtMinimumZoom,
                  self.hasFullResolutionImage,
                  let downsampled else {
                return
            }
            if let current = self.imageView.image {
                let curMaxPx = max(current.size.width * current.scale, current.size.height * current.scale)
                let nextMaxPx = max(downsampled.size.width * downsampled.scale, downsampled.size.height * downsampled.scale)
                guard nextMaxPx < curMaxPx - 16 else { return }
            }
            self.imageView.image = downsampled
            self.hasFullResolutionImage = false
        }
    }

    func releaseResourcesOnDismiss() {
        cancelPendingLoads()
        clearOCRBubbles()
        hideProgressIndicator(animated: false)
        initialUgoiraFrame = nil
        imageView.image = nil
        hasTargetImage = false
        hasFullResolutionImage = false
        hasUgoiraFrame = false
        baseFittedSize = .zero
        lastLayoutBoundsSize = .zero
        needsLayoutToFitOnZoomReset = false
    }

    // MARK: - Translated Comic Bubble Typesetting Overlay Management

    private var pendingTranslatedBlocks: (blocks: [ComicRenderedBlock], targetLanguage: AppLanguagePolicy)?

    var hasTranslatedBlocks: Bool {
        !typesetBubbleViews.isEmpty || pendingTranslatedBlocks != nil
    }

    func setTranslatedBlocks(_ blocks: [ComicRenderedBlock], targetLanguage: AppLanguagePolicy, animated: Bool = true) {
        guard isViewLoaded else {
            pendingTranslatedBlocks = blocks.isEmpty ? nil : (blocks, targetLanguage)
            return
        }
        pendingTranslatedBlocks = nil
        clearOCRBubbles()
        guard !blocks.isEmpty else { return }
        ocrOverlayContainer.isHidden = false
        for item in blocks {
            let bubbleView = ComicTypesetBubbleView(rendered: item, targetLanguage: targetLanguage)
            ocrOverlayContainer.addSubview(bubbleView)
            typesetBubbleViews.append(bubbleView)
        }
        layoutOCRBubbles()
        if animated && !UIAccessibility.isReduceMotionEnabled {
            ocrOverlayContainer.alpha = 0
            UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                self.ocrOverlayContainer.alpha = 1
            }
        } else {
            ocrOverlayContainer.alpha = 1
        }
    }

    func clearOCRBubbles() {
        pendingTranslatedBlocks = nil
        typesetBubbleViews.forEach { $0.removeFromSuperview() }
        typesetBubbleViews.removeAll()
        ocrOverlayContainer.isHidden = true
        ocrOverlayContainer.alpha = 1
    }

    private func layoutOCRBubbles() {
        guard !typesetBubbleViews.isEmpty else { return }
        let canvas = imageView.bounds
        guard canvas.width > 20, canvas.height > 20 else { return }
        ocrOverlayContainer.frame = canvas

        for bubbleView in typesetBubbleViews {
            let nr = bubbleView.rendered.block.normalizedRect
            let rawRect = CGRect(
                x: nr.minX * canvas.width,
                y: nr.minY * canvas.height,
                width: nr.width * canvas.width,
                height: nr.height * canvas.height
            )
            bubbleView.configureForLayout(rawRect: rawRect, canvasBounds: canvas)
        }
        onOCROverlayLayoutDidUpdate?()
    }

    func setInteractionLockedForGuide(_ locked: Bool) {
        guard isInteractionLockedForGuide != locked else { return }
        isInteractionLockedForGuide = locked
        guard isViewLoaded else { return }
        scrollView.isScrollEnabled = !locked
        scrollView.pinchGestureRecognizer?.isEnabled = !locked
        doubleTapGesture?.isEnabled = !locked
        singleTapGesture?.isEnabled = !locked
        #if targetEnvironment(macCatalyst)
        macDragPanGesture?.isEnabled = !locked
        #endif
        if locked {
            scrollView.panGestureRecognizer.isEnabled = false
            if scrollView.isDecelerating {
                scrollView.setContentOffset(scrollView.contentOffset, animated: false)
            }
        } else {
            syncZoomAndPagingState()
        }
    }

    func spotlightCandidate(
        for bubbleView: ComicTypesetBubbleView,
        in targetView: UIView,
        index: Int = 0
    ) -> ComicSpotlightCandidate? {
        guard isViewLoaded,
              !ocrOverlayContainer.isHidden,
              bubbleView.superview === ocrOverlayContainer,
              !bubbleView.isHidden,
              bubbleView.alpha > 0.01 else {
            return nil
        }
        let b = bubbleView.bounds
        guard b.width > 4, b.height > 4 else { return nil }
        let p0 = bubbleView.convert(CGPoint(x: b.minX, y: b.minY), to: targetView)
        let p1 = bubbleView.convert(CGPoint(x: b.maxX, y: b.minY), to: targetView)
        let p2 = bubbleView.convert(CGPoint(x: b.maxX, y: b.maxY), to: targetView)
        let p3 = bubbleView.convert(CGPoint(x: b.minX, y: b.maxY), to: targetView)
        let center = bubbleView.convert(CGPoint(x: b.midX, y: b.midY), to: targetView)

        let onScreenW = hypot(p1.x - p0.x, p1.y - p0.y)
        let onScreenH = hypot(p3.x - p0.x, p3.y - p0.y)
        let rotation = atan2(p1.y - p0.y, p1.x - p0.x)
        let minX = min(min(p0.x, p1.x), min(p2.x, p3.x))
        let maxX = max(max(p0.x, p1.x), max(p2.x, p3.x))
        let minY = min(min(p0.y, p1.y), min(p2.y, p3.y))
        let maxY = max(max(p0.y, p1.y), max(p2.y, p3.y))
        let boundingRect = CGRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
        let scale = max(0.5, onScreenW / max(1, b.width))
        let nr = bubbleView.rendered.block.normalizedRect
        let plainText = ComicColorMarkupParser.stripTags(bubbleView.rendered.block.translatedText)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return ComicSpotlightCandidate(
            index: index,
            center: center,
            size: CGSize(width: onScreenW, height: onScreenH),
            rotationRadians: rotation,
            cornerRadius: bubbleView.visualCornerRadius * scale,
            boundingRect: boundingRect,
            normalizedArea: max(0, nr.width * nr.height),
            hasTranslatedText: !plainText.isEmpty,
            isPeekingOriginal: bubbleView.isPeekingOriginal
        )
    }

    func spotlightCandidates(
        in targetView: UIView
    ) -> [(bubble: ComicTypesetBubbleView, candidate: ComicSpotlightCandidate)] {
        guard isViewLoaded, !ocrOverlayContainer.isHidden, !typesetBubbleViews.isEmpty else { return [] }
        var out: [(bubble: ComicTypesetBubbleView, candidate: ComicSpotlightCandidate)] = []
        out.reserveCapacity(typesetBubbleViews.count)
        for bubbleView in typesetBubbleViews {
            if let candidate = spotlightCandidate(for: bubbleView, in: targetView, index: out.count) {
                out.append((bubbleView, candidate))
            }
        }
        return out
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let touchedView = touch.view,
           touchedView.isDescendant(of: ocrOverlayContainer),
           touchedView !== ocrOverlayContainer {
            return false
        }
        return true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let boundsSize = scrollView.bounds.size
        guard boundsSize.width > 0, boundsSize.height > 0 else { return }
        let sizeChanged = abs(boundsSize.width - lastLayoutBoundsSize.width) > 0.1
            || abs(boundsSize.height - lastLayoutBoundsSize.height) > 0.1
        let isAtMinZoom = scrollView.zoomScale <= scrollView.minimumZoomScale + 0.001
        if sizeChanged || needsLayoutToFitOnZoomReset || baseFittedSize == .zero {
            if isAtMinZoom && !scrollView.isZooming {
                applyPendingLayoutToFitOnZoomReset()
            } else {
                if sizeChanged {
                    needsLayoutToFitOnZoomReset = true
                }
                centerImage()
            }
        } else {
            centerImage()
        }
    }

    func setPreferOriginal(_ prefer: Bool) {
        guard prefer != preferOriginal else { return }
        preferOriginal = prefer
        if !isUgoiraMode && !hasUgoiraFrame {
            loadImage()
        }
    }

    private func loadSilentUgoiraCoverPreview() {
        guard isUgoiraMode, !hasUgoiraFrame else { return }
        let coverPath = page.previewPath ?? page.lowPreviewPath
        let coverUrl = page.previewUrl ?? page.lowPreviewUrl
        guard (coverPath?.isEmpty == false) || (coverUrl?.isEmpty == false) else { return }
        loadGeneration &+= 1
        let gen = loadGeneration
        fallbackToken = NativeArtworkImageLoader.shared.loadImage(
            path: coverPath,
            url: coverUrl,
            priority: false,
            maxPixelDimension: 1440
        ) { [weak self] cover in
            guard let self, self.loadGeneration == gen else { return }
            self.fallbackToken = nil
            guard !self.hasUgoiraFrame, let cover else { return }
            self.imageView.setArtworkImage(cover, animated: true)
            if self.scrollView.zoomScale <= self.scrollView.minimumZoomScale + 0.001 && !self.scrollView.isZooming {
                self.layoutImageToFit()
            } else {
                self.needsLayoutToFitOnZoomReset = true
            }
        }
    }

    func setUgoiraFrame(_ image: UIImage) {
        if !hasUgoiraFrame {
            loadGeneration &+= 1
            hasUgoiraFrame = true
            hasTargetImage = true
            NativeArtworkImageLoader.shared.cancel(imageToken)
            NativeArtworkImageLoader.shared.cancel(fallbackToken)
            imageToken = nil
            fallbackToken = nil
            hideProgressIndicator(animated: false)
        }
        let needsInitialLayout = imageView.image == nil || imageView.frame.width < 1 || imageView.frame.height < 1
        imageView.image = image
        if needsInitialLayout {
            if scrollView.zoomScale <= scrollView.minimumZoomScale + 0.001 && !scrollView.isZooming {
                layoutImageToFit()
            } else {
                needsLayoutToFitOnZoomReset = true
            }
        }
    }

    // MARK: - UIContextMenuInteractionDelegate

    // 用户决策：开启「长按作品直接下载」后大图查看器原长按菜单失效，长按直接下载当前单张图。
    @objc private func handleDirectDownloadLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              !isInteractionLockedForGuide,
              PixAPRuntime.shared.settings.longPressDirectDownload else { return }
        PixAPHaptics.impact(.medium)
        onContextSave?()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard !isInteractionLockedForGuide,
              !PixAPRuntime.shared.settings.longPressDirectDownload else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let saveAction = UIAction(
                title: self.l10n("save_original_image", fallback: "保存原图"),
                image: UIImage(systemName: "arrow.down.circle")
            ) { [weak self] _ in
                self?.onContextSave?()
            }
            let copyAction = UIAction(
                title: self.l10n("copy_original_image", fallback: "复制原图"),
                image: UIImage(systemName: "photo.on.rectangle")
            ) { [weak self] _ in
                self?.onContextCopy?()
            }
            let reverseSearchAction = UIAction(
                title: self.l10n("reverse_image_search", fallback: "以图搜图"),
                image: UIImage(systemName: "photo.badge.magnifyingglass")
            ) { [weak self] _ in
                self?.onContextReverseSearch?()
            }
            var menuItems: [UIAction] = [saveAction, copyAction, reverseSearchAction]
            if self.isOCRMenuVisibleProvider?() ?? false {
                let active = self.isOCROverlayActiveProvider?() ?? false
                let ocrAction = UIAction(
                    title: active
                        ? self.l10n("ocr_hide_translation", fallback: "隐藏图片翻译")
                        : self.l10n("ocr_translate_image", fallback: "翻译图片文字"),
                    image: UIImage(systemName: active ? "eye.slash" : "text.viewfinder")
                ) { [weak self] _ in
                    self?.onContextOCRTranslate?()
                }
                menuItems.append(ocrAction)
            }
            return UIMenu(title: "", children: menuItems)
        }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        return UITargetedPreview(view: imageView, parameters: params)
    }

    private func updateProgressBarPlacement(hasPreviewImage: Bool) {
        progressCenterYConstraint.isActive = !hasPreviewImage
        progressBottomConstraint.isActive = hasPreviewImage
    }

    private func showProgressIndicator(initialFraction: Double? = nil) {
        isShowingProgress = true
        progressContainer.layer.removeAllAnimations()
        progressContainer.isHidden = false
        progressContainer.alpha = 1
        applyDownloadProgress(initialFraction, animated: false)
    }

    private func applyDownloadProgress(_ fraction: Double?, animated: Bool = true) {
        guard isShowingProgress else { return }
        if let fraction {
            let clamped = min(max(fraction, 0.0), 1.0)
            progressBar.setProgress(clamped, animated: animated)
            let pct = min(100, max(0, Int((clamped * 100.0).rounded())))
            progressPercentLabel.text = "\(pct)%"
            if progressPercentLabel.isHidden {
                progressPercentLabel.isHidden = false
            }
        } else {
            progressBar.setProgress(nil, animated: animated)
            if !progressPercentLabel.isHidden {
                progressPercentLabel.isHidden = true
            }
        }
    }

    private func hideProgressIndicator(animated: Bool) {
        guard isShowingProgress || !progressContainer.isHidden else { return }
        isShowingProgress = false
        let cleanup = {
            self.progressBar.stopAnimating(animated: false)
            self.progressPercentLabel.isHidden = true
            self.progressPercentLabel.text = nil
            self.progressContainer.isHidden = true
            self.progressContainer.alpha = 1
        }
        if animated && !UIAccessibility.isReduceMotionEnabled && view.window != nil {
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                self.progressContainer.alpha = 0
            } completion: { _ in
                if !self.isShowingProgress {
                    cleanup()
                }
            }
        } else {
            cleanup()
        }
    }

    // 用户决策：大图未放大时保证渲染分辨率至少不低于屏幕分辨率；放大后按需整图加载完整原分辨率，避免拖动时出现瓦片由模糊变清晰。
    private func unzoomedDisplayMaxPixelDimension() -> CGFloat {
        let scale = max(traitCollection.displayScale, 2.0)
        #if targetEnvironment(macCatalyst)
        let bounds = macResolvedUnzoomedBounds()
        #else
        let bounds = view.bounds.width > 20
            ? view.bounds.size
            : (view.window?.bounds.size ?? view.window?.windowScene?.screen.bounds.size ?? CGSize(width: 430, height: 932))
        #endif
        let screenLongPx = max(bounds.width, bounds.height) * scale
        let screenShortPx = min(bounds.width, bounds.height) * scale
        let baseMaxPx = min(3072, max(2048, ceil(screenLongPx * 1.15)))
        if page.width > 0 && page.height > 0 {
            let ratio = max(
                CGFloat(page.width) / CGFloat(page.height),
                CGFloat(page.height) / CGFloat(page.width)
            )
            if ratio > 1.8 {
                let neededLongPx = ceil(screenShortPx * 1.15 * ratio)
                return min(4096, max(baseMaxPx, neededLongPx))
            }
        }
        return baseMaxPx
    }

    private func isImageAlreadyFullResolution(
        _ image: UIImage,
        requestedBucketMaxPx: CGFloat?,
        targetPath: String?,
        targetUrl: String?
    ) -> Bool {
        guard let requestedBucketMaxPx else { return true }
        guard let quantizedBucket = NativeArtworkImageLoader.quantizedPixelBucket(for: requestedBucketMaxPx) else {
            // Above the highest quantization tier (> 4096 px), the loader already decodes full-res.
            return true
        }
        let pxW = image.size.width * image.scale
        let pxH = image.size.height * image.scale
        let decodedLongPx = max(pxW, pxH)
        if let sourceLongPx = NativeArtworkImageLoader.shared.localSourceLongPixelDimension(
            path: targetPath,
            url: targetUrl
        ) {
            return decodedLongPx >= CGFloat(sourceLongPx) - 2
        }
        let bucketCeiling = CGFloat(quantizedBucket)
        // If decoded long edge is strictly smaller than the actual quantized decode ceiling,
        // the source asset itself was <= bucket and decoded at 100% native resolution;
        // if strictly larger, an already-resident full-res bitmap was returned directly.
        return decodedLongPx < (bucketCeiling - 16) || decodedLongPx > (bucketCeiling + 16)
    }

    func upgradeToFullResolutionIfNeeded() {
        NativeArtworkImageLoader.shared.cancel(downgradeToken)
        downgradeToken = nil
        guard !isUgoiraMode, !hasUgoiraFrame, hasTargetImage, !hasFullResolutionImage, fullResToken == nil else {
            return
        }
        let targetPath = preferOriginal ? (page.originalPath ?? page.previewPath) : (page.previewPath ?? page.originalPath)
        let targetUrl = preferOriginal ? (page.originalUrl ?? page.previewUrl) : (page.previewUrl ?? page.originalUrl)
        guard (targetPath?.isEmpty == false) || (targetUrl?.isEmpty == false) else { return }

        if let fullCached = NativeArtworkImageLoader.shared.cachedImage(
            path: targetPath,
            url: targetUrl,
            maxPixelDimension: nil
        ) {
            hasFullResolutionImage = true
            imageView.image = fullCached
            return
        }

        let gen = loadGeneration
        fullResToken = NativeArtworkImageLoader.shared.loadImage(
            path: targetPath,
            url: targetUrl,
            priority: true,
            maxPixelDimension: nil
        ) { [weak self] fullImage in
            guard let self, self.loadGeneration == gen else { return }
            self.fullResToken = nil
            // If the user already zoomed back out to 1.0x while decoding, keep the lighter screen-native bitmap.
            guard !self.hasUgoiraFrame, !self.isAtMinimumZoom, let fullImage else { return }
            self.hasFullResolutionImage = true
            // Swap the whole full-resolution bitmap directly in place without altering
            // `imageView.frame` or `scrollView.zoomScale`, so zooming/panning never jumps or tiles.
            self.imageView.image = fullImage
        }
    }

    private func loadImage() {
        guard !isUgoiraMode, !hasUgoiraFrame else { return }
        loadGeneration &+= 1
        let gen = loadGeneration
        NativeArtworkImageLoader.shared.cancel(imageToken)
        NativeArtworkImageLoader.shared.cancel(fallbackToken)
        NativeArtworkImageLoader.shared.cancel(fullResToken)
        NativeArtworkImageLoader.shared.cancel(downgradeToken)
        imageToken = nil
        fallbackToken = nil
        fullResToken = nil
        downgradeToken = nil
        hasTargetImage = false
        hasFullResolutionImage = false

        let targetPath = preferOriginal ? (page.originalPath ?? page.previewPath) : (page.previewPath ?? page.originalPath)
        let targetUrl = preferOriginal ? (page.originalUrl ?? page.previewUrl) : (page.previewUrl ?? page.originalUrl)
        let displayMaxPx = unzoomedDisplayMaxPixelDimension()
        let isCurrentlyZoomed = scrollView.zoomScale > scrollView.minimumZoomScale + 0.06
        let requestedMaxPx: CGFloat? = isCurrentlyZoomed ? nil : displayMaxPx

        // Fast RAM hit: prefer already-resident full-res, otherwise hit the screen-native display bucket.
        if let fullCached = NativeArtworkImageLoader.shared.cachedImage(path: targetPath, url: targetUrl, maxPixelDimension: nil) {
            hasTargetImage = true
            hasFullResolutionImage = true
            imageView.image = fullCached
            hideProgressIndicator(animated: false)
            if scrollView.zoomScale <= scrollView.minimumZoomScale + 0.001 && !scrollView.isZooming {
                layoutImageToFit()
            } else {
                needsLayoutToFitOnZoomReset = true
            }
            return
        }
        if !isCurrentlyZoomed,
           let displayCached = NativeArtworkImageLoader.shared.cachedImage(
               path: targetPath,
               url: targetUrl,
               maxPixelDimension: displayMaxPx
           ) {
            hasTargetImage = true
            hasFullResolutionImage = isImageAlreadyFullResolution(
                displayCached,
                requestedBucketMaxPx: displayMaxPx,
                targetPath: targetPath,
                targetUrl: targetUrl
            )
            imageView.image = displayCached
            hideProgressIndicator(animated: false)
            if scrollView.zoomScale <= scrollView.minimumZoomScale + 0.001 && !scrollView.isZooming {
                layoutImageToFit()
            } else {
                needsLayoutToFitOnZoomReset = true
            }
            return
        }

        // Frame-0 cached preview immediately so there is never a black flash
        // (checks downsampled detail buckets too while keeping full-res target untouched).
        // Preserve any already-displayed preview image so toggling HD or failing high-res
        // load never downgrades or clears the visible artwork!
        if imageView.image == nil,
           let preview = NativeArtworkImageLoader.shared.cachedBestAvailableImage(path: page.previewPath, url: page.previewUrl)
            ?? NativeArtworkImageLoader.shared.cachedBestAvailableImage(path: page.lowPreviewPath, url: page.lowPreviewUrl) {
            imageView.image = preview
            if scrollView.zoomScale <= scrollView.minimumZoomScale + 0.001 && !scrollView.isZooming {
                layoutImageToFit()
            } else {
                needsLayoutToFitOnZoomReset = true
            }
        }

        let hasPreview = imageView.image != nil
        updateProgressBarPlacement(hasPreviewImage: hasPreview)
        showProgressIndicator(initialFraction: nil)

        // If no image is visible yet and a lower-res preview exists, load it concurrently
        // so the viewer populates quickly while the full target image downloads.
        if !hasPreview {
            let quickPath = preferOriginal ? (page.previewPath ?? page.lowPreviewPath) : page.lowPreviewPath
            let quickUrl = preferOriginal ? (page.previewUrl ?? page.lowPreviewUrl) : page.lowPreviewUrl
            let isDifferent = (quickPath != targetPath || quickUrl != targetUrl)
            if isDifferent && ((quickPath?.isEmpty == false) || (quickUrl?.isEmpty == false)) {
                fallbackToken = NativeArtworkImageLoader.shared.loadImage(
                    path: quickPath,
                    url: quickUrl,
                    priority: true
                ) { [weak self] quickImage in
                    guard let self, self.loadGeneration == gen else { return }
                    self.fallbackToken = nil
                    guard !self.hasTargetImage, !self.hasUgoiraFrame, let quickImage else { return }
                    self.imageView.setArtworkImage(quickImage, animated: true)
                    if self.scrollView.zoomScale <= self.scrollView.minimumZoomScale + 0.001 && !self.scrollView.isZooming {
                        self.layoutImageToFit()
                    } else {
                        self.needsLayoutToFitOnZoomReset = true
                    }
                    self.updateProgressBarPlacement(hasPreviewImage: true)
                }
            }
        }

        imageToken = NativeArtworkImageLoader.shared.loadImage(
            path: targetPath,
            url: targetUrl,
            priority: true,
            maxPixelDimension: requestedMaxPx,
            onProgress: { [weak self] fraction in
                guard let self, self.loadGeneration == gen, !self.hasTargetImage, !self.hasUgoiraFrame else { return }
                self.applyDownloadProgress(fraction, animated: true)
            }
        ) { [weak self] image in
            guard let self, self.loadGeneration == gen else { return }
            self.imageToken = nil
            guard !self.hasUgoiraFrame else { return }
            if let image {
                self.hasTargetImage = true
                self.hasFullResolutionImage = self.isImageAlreadyFullResolution(
                    image,
                    requestedBucketMaxPx: requestedMaxPx,
                    targetPath: targetPath,
                    targetUrl: targetUrl
                )
                if let fallbackToken = self.fallbackToken {
                    NativeArtworkImageLoader.shared.cancel(fallbackToken)
                    self.fallbackToken = nil
                }
                if self.isShowingProgress && !self.progressPercentLabel.isHidden {
                    self.applyDownloadProgress(1.0, animated: false)
                }
                self.hideProgressIndicator(animated: true)
                self.imageView.setArtworkImage(image, animated: true)
                if self.scrollView.zoomScale <= self.scrollView.minimumZoomScale + 0.001 && !self.scrollView.isZooming {
                    self.layoutImageToFit()
                } else {
                    self.needsLayoutToFitOnZoomReset = true
                    if self.scrollView.zoomScale > self.scrollView.minimumZoomScale + 0.06 {
                        self.upgradeToFullResolutionIfNeeded()
                    }
                }
            } else {
                self.hideProgressIndicator(animated: true)
                // Preserve any already-displayed preview image when high-res original fails!
                // If nothing is visible yet and `fallbackToken` isn't already fetching a lower tier,
                // gracefully fall back to the preview asset if different from the failed target.
                if self.imageView.image == nil, self.fallbackToken == nil, self.preferOriginal {
                    let fbPath = self.page.previewPath ?? self.page.lowPreviewPath
                    let fbUrl = self.page.previewUrl ?? self.page.lowPreviewUrl
                    if (fbPath != targetPath || fbUrl != targetUrl),
                       ((fbPath?.isEmpty == false) || (fbUrl?.isEmpty == false)) {
                        self.fallbackToken = NativeArtworkImageLoader.shared.loadImage(
                            path: fbPath,
                            url: fbUrl,
                            priority: true
                        ) { [weak self] fallbackImg in
                            guard let self, self.loadGeneration == gen else { return }
                            self.fallbackToken = nil
                            guard self.imageView.image == nil, !self.hasUgoiraFrame, let fallbackImg else { return }
                            self.imageView.setArtworkImage(fallbackImg, animated: true)
                            if self.scrollView.zoomScale <= self.scrollView.minimumZoomScale + 0.001 && !self.scrollView.isZooming {
                                self.layoutImageToFit()
                            } else {
                                self.needsLayoutToFitOnZoomReset = true
                            }
                        }
                    }
                }
            }
        }
    }

    private func layoutImageToFit() {
        let boundsSize = scrollView.bounds.size
        guard boundsSize.width > 0, boundsSize.height > 0 else { return }
        lastLayoutBoundsSize = boundsSize
        needsLayoutToFitOnZoomReset = false
        let aspect: CGFloat
        if let image = imageView.image, image.size.height > 0 {
            aspect = image.size.width / image.size.height
        } else if page.height > 0 {
            aspect = CGFloat(page.width) / CGFloat(page.height)
        } else {
            aspect = 1.0
        }
        var targetWidth = boundsSize.width
        var targetHeight = targetWidth / max(aspect, 0.05)
        if targetHeight > boundsSize.height {
            targetHeight = boundsSize.height
            targetWidth = targetHeight * aspect
        }
        baseFittedSize = CGSize(width: targetWidth, height: targetHeight)
        let coverScale = max(
            boundsSize.width / max(targetWidth, 1),
            boundsSize.height / max(targetHeight, 1)
        )
        scrollView.maximumZoomScale = max(4.0, coverScale * 2.4)
        imageView.frame = CGRect(
            x: (boundsSize.width - targetWidth) / 2,
            y: (boundsSize.height - targetHeight) / 2,
            width: targetWidth,
            height: targetHeight
        )
        scrollView.contentSize = imageView.frame.size
        centerImage()
        layoutOCRBubbles()
        syncZoomAndPagingState()
    }

    func syncZoomAndPagingState() {
        guard isViewLoaded else { return }
        // Disable the inner scroll view's pan recognizer completely at 1.0x so `UIPageViewController`
        // receives every unzoomed flick with zero delay and full native velocity.
        let panEnabled = !isInteractionLockedForGuide && !isAtMinimumZoom
        if scrollView.panGestureRecognizer.isEnabled != panEnabled {
            scrollView.panGestureRecognizer.isEnabled = panEnabled
        }
        let canTurn = canTurnPageHorizontally
        if lastReportedCanTurnPage != canTurn {
            lastReportedCanTurnPage = canTurn
            onHorizontalBoundaryStateChanged?()
        }
        onZoomScaleChanged?(scrollView.zoomScale, scrollView.maximumZoomScale)
    }

    var currentCoverScale: CGFloat {
        let boundsSize = scrollView.bounds.size
        guard boundsSize.width > 0, boundsSize.height > 0 else { return 1.0 }
        let fitted = (baseFittedSize.width > 0 && baseFittedSize.height > 0)
            ? baseFittedSize
            : imageView.bounds.size
        guard fitted.width > 0, fitted.height > 0 else { return 1.0 }
        return max(boundsSize.width / fitted.width, boundsSize.height / fitted.height)
    }

    func centerImage() {
        let boundsSize = scrollView.bounds.size
        var frameToCenter = imageView.frame
        frameToCenter.origin.x = frameToCenter.width < boundsSize.width
            ? (boundsSize.width - frameToCenter.width) / 2 : 0
        frameToCenter.origin.y = frameToCenter.height < boundsSize.height
            ? (boundsSize.height - frameToCenter.height) / 2 : 0
        imageView.frame = frameToCenter
    }

    func applyPendingLayoutToFitOnZoomReset() {
        needsLayoutToFitOnZoomReset = false
        if abs(scrollView.zoomScale - scrollView.minimumZoomScale) > 0.0001 {
            scrollView.zoomScale = scrollView.minimumZoomScale
        }
        layoutImageToFit()
        scrollView.contentOffset = .zero
    }

    @objc private func handleSingleTap() {
        guard !isInteractionLockedForGuide else { return }
        onSingleTap?()
    }

    // 用户决策：大图查看器双击三段缩放：首次充满屏幕（cover）→ 再次放大 → 第三次恢复初始完整适配。
    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard !isInteractionLockedForGuide else { return }
        let boundsSize = scrollView.bounds.size
        guard boundsSize.width > 0, boundsSize.height > 0 else { return }

        let fitted = (baseFittedSize.width > 0 && baseFittedSize.height > 0)
            ? baseFittedSize
            : imageView.bounds.size
        guard fitted.width > 0, fitted.height > 0 else { return }

        let coverScale = currentCoverScale
        scrollView.maximumZoomScale = max(4.0, coverScale * 2.4)

        let hasMeaningfulCover = coverScale > 1.12
        let zoomedInScale = min(scrollView.maximumZoomScale, max(coverScale * 1.8, 2.5))
        let currentScale = scrollView.zoomScale

        let targetScale: CGFloat
        if currentScale <= 1.05 {
            // Stage 1: Initial aspect-fit -> fill screen edge-to-edge (cover), or zoom in directly if already full-screen.
            targetScale = hasMeaningfulCover ? coverScale : zoomedInScale
        } else if hasMeaningfulCover && currentScale < coverScale * 1.18 {
            // Stage 2: Near cover -> zoom in further for fine detail inspection.
            targetScale = zoomedInScale
        } else {
            // Stage 3: Zoomed in -> smoothly reset back to initial aspect-fit.
            targetScale = 1.0
        }

        let tapInImage = gesture.location(in: imageView)
        if targetScale > scrollView.minimumZoomScale + 0.06 {
            upgradeToFullResolutionIfNeeded()
        }
        UIView.animate(springDuration: 0.34, bounce: 0.08) {
            self.scrollView.zoomScale = targetScale
            if targetScale <= self.scrollView.minimumZoomScale + 0.001 {
                if self.needsLayoutToFitOnZoomReset {
                    self.applyPendingLayoutToFitOnZoomReset()
                } else {
                    self.centerImage()
                    self.scrollView.contentOffset = .zero
                }
            } else {
                self.centerImage()
                let scaledW = fitted.width * targetScale
                let scaledH = fitted.height * targetScale
                let maxOffsetX = max(0, scaledW - boundsSize.width)
                let maxOffsetY = max(0, scaledH - boundsSize.height)
                let desiredX = tapInImage.x * targetScale - boundsSize.width * 0.5
                let desiredY = tapInImage.y * targetScale - boundsSize.height * 0.5
                self.scrollView.contentOffset = CGPoint(
                    x: min(max(0, desiredX), maxOffsetX),
                    y: min(max(0, desiredY), maxOffsetY)
                )
            }
        }
        syncZoomAndPagingState()
    }

    func resetZoomToMinimum() {
        NativeArtworkImageLoader.shared.cancel(fullResToken)
        fullResToken = nil
        guard isViewLoaded else { return }
        if abs(scrollView.zoomScale - scrollView.minimumZoomScale) > 0.001 {
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: false)
        }
        scrollView.setContentOffset(.zero, animated: false)
        centerImage()
        layoutOCRBubbles()
        syncZoomAndPagingState()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // Keep full silky `.normal` inertia inside the zoomed image, while stopping horizontal
        // rubber-band overshoot ONLY on edges that lead to a sibling page so the image lands
        // crisply flush and the very next swipe turns the page cleanly.
        guard !isAtMinimumZoom,
              !scrollView.isZooming,
              scrollView.contentSize.width > scrollView.bounds.width + 1 else {
            syncZoomAndPagingState()
            return
        }
        let minX = -scrollView.adjustedContentInset.left
        let maxX = max(minX, scrollView.contentSize.width - scrollView.bounds.width + scrollView.adjustedContentInset.right)
        var offset = scrollView.contentOffset
        var clamped = false
        if offset.x < minX, hasVisualLeftSiblingPage?() == true {
            offset.x = minX
            clamped = true
        } else if offset.x > maxX, hasVisualRightSiblingPage?() == true {
            offset.x = maxX
            clamped = true
        }
        if clamped {
            if scrollView.isDecelerating && !scrollView.isTracking {
                // Halt horizontal deceleration cleanly when landing flush on a sibling-page boundary
                // so `isDecelerating` clears immediately and the next touch can flip pages without delay.
                scrollView.setContentOffset(offset, animated: false)
            } else {
                scrollView.contentOffset = offset
            }
        }
        syncZoomAndPagingState()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        if needsLayoutToFitOnZoomReset,
           !scrollView.isZooming,
           scrollView.zoomScale <= scrollView.minimumZoomScale + 0.001 {
            applyPendingLayoutToFitOnZoomReset()
        } else {
            centerImage()
        }
        if scrollView.zoomScale > scrollView.minimumZoomScale + 0.06 {
            upgradeToFullResolutionIfNeeded()
        }
        syncZoomAndPagingState()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            onInteractiveGestureEnded?()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        onInteractiveGestureEnded?()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        if needsLayoutToFitOnZoomReset && scale <= scrollView.minimumZoomScale + 0.001 {
            if UIAccessibility.isReduceMotionEnabled {
                applyPendingLayoutToFitOnZoomReset()
            } else {
                UIView.animate(springDuration: 0.28, bounce: 0.06) {
                    self.applyPendingLayoutToFitOnZoomReset()
                }
            }
        } else {
            centerImage()
        }
        syncZoomAndPagingState()
        onInteractiveGestureEnded?()
    }
}
