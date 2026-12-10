import PixAPCore
import UIKit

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
    UIGestureRecognizerDelegate {

    struct Callbacks {
        let onSavePage: (_ pageIndex: Int) -> Void
        let onToggleBookmark: () -> Bool
        let onSharePage: (_ pageIndex: Int, _ sourceView: UIView) -> Void
        let onCopyPage: ((_ pageIndex: Int) -> Void)?
        let onReverseSearchPage: ((_ pageIndex: Int, _ image: UIImage) -> Void)?

        init(
            onSavePage: @escaping (_ pageIndex: Int) -> Void,
            onToggleBookmark: @escaping () -> Bool,
            onSharePage: @escaping (_ pageIndex: Int, _ sourceView: UIView) -> Void,
            onCopyPage: ((_ pageIndex: Int) -> Void)? = nil,
            onReverseSearchPage: ((_ pageIndex: Int, _ image: UIImage) -> Void)? = nil
        ) {
            self.onSavePage = onSavePage
            self.onToggleBookmark = onToggleBookmark
            self.onSharePage = onSharePage
            self.onCopyPage = onCopyPage
            self.onReverseSearchPage = onReverseSearchPage
        }
    }

    private let pages: [ArtworkDetailPayload.PageImage]
    private var currentIndex: Int
    private var preferOriginal: Bool
    private let hideHDToggle: Bool
    private var isBookmarked: Bool
    private let artworkID: Int
    private let isUgoira: Bool
    private let isManga: Bool
    private let callbacks: Callbacks

    private let pageVC: UIPageViewController
    private var pullDownPan: UIPanGestureRecognizer?
    private var rightEdgePan: UIScreenEdgePanGestureRecognizer?
    private var settingsObserver: NSObjectProtocol?
    private let topBar = UIView()
    private let closeButton = UIButton(type: .system)
    private let pagePill = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let pageLabel = UILabel()
    private let hdButton = UIButton(type: .system)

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
    private var isViewCurrentlyVisible = false
    private var lifecycleObservers: [NSObjectProtocol] = []

    private let bottomBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let bottomStack = UIStackView()
    private let saveButton = UIButton(type: .system)
    private let bookmarkButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)

    private var chromeVisible = true
    override var prefersStatusBarHidden: Bool { !chromeVisible }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    private var isMangaRTL: Bool {
        // 用户决策：默认关闭「大图查看漫画时向右翻页」开关；开启后查看多页漫画大图采用右滑进入下一页，且每次打开漫画大图均显示「漫画右滑翻页」轻量提示。
        isManga && pages.count > 1 && PixAPRuntime.shared.settings.mangaZoomRTL
    }

    private var currentPageController: ZoomableImagePageController? {
        pageVC.viewControllers?.first as? ZoomableImagePageController
    }

    // 用户决策：大图查看器 `.zoom` 交互关闭必须严格校验 `context.willBegin`、当前页处于最小缩放且触控点避开顶/底栏与 Ugoira 控制条。
    func makeZoomOptions() -> UIViewController.Transition.ZoomOptions {
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { [weak self] context in
            guard context.willBegin else { return false }
            guard let self else { return true }
            return !self.isInteractiveDismissBlocked(at: context.location)
        }
        return options
    }

    private func isInteractiveDismissBlocked(at locationInView: CGPoint) -> Bool {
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
        releaseUgoiraResources()
        mangaTipDismissWorkItem?.cancel()
        if let observer = settingsObserver {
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

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        lastAppliedMangaRTL = isMangaRTL

        addChild(pageVC)
        pageVC.view.frame = view.bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageVC.dataSource = self
        pageVC.delegate = self
        view.addSubview(pageVC.view)
        pageVC.didMove(toParent: self)

        if let initial = makePageController(at: currentIndex) {
            pageVC.setViewControllers([initial], direction: .forward, animated: false)
        }

        buildTopBar()
        buildMangaTipPill()
        buildBottomBar()
        buildUgoiraScrubberBar()
        // When opened without UIKit `.zoom` transition, install fallback pull-down dismiss
        // so it never competes with `.zoom`'s native interactive dismiss gesture.
        if preferredTransition == nil {
            installPullDownDismissGesture()
        }
        installRightEdgeDismissGesture()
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
            self.rightEdgePan?.isEnabled = PixAPRuntime.shared.settings.artworkRightEdgeBack
            self.rebuildShareMenu()
            let nextRTL = self.isMangaRTL
            if nextRTL != self.lastAppliedMangaRTL {
                self.lastAppliedMangaRTL = nextRTL
                if let current = self.currentPageController {
                    self.pageVC.setViewControllers([current], direction: .forward, animated: false)
                }
            }
        }
    }

    private func installPullDownDismissGesture() {
        let downPan = UIPanGestureRecognizer(target: self, action: #selector(handlePullDownPan(_:)))
        downPan.maximumNumberOfTouches = 1
        downPan.delegate = self
        view.addGestureRecognizer(downPan)
        pullDownPan = downPan
    }

    private func installRightEdgeDismissGesture() {
        let rightEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleRightEdgePan(_:)))
        rightEdge.edges = .right
        rightEdge.delegate = self
        rightEdge.isEnabled = PixAPRuntime.shared.settings.artworkRightEdgeBack
        view.addGestureRecognizer(rightEdge)
        rightEdgePan = rightEdge

        for subview in pageVC.view.subviews {
            if let sv = subview as? UIScrollView {
                sv.panGestureRecognizer.require(toFail: rightEdge)
            }
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === rightEdgePan {
            guard PixAPRuntime.shared.settings.artworkRightEdgeBack else { return false }
            guard presentedViewController == nil, transitionCoordinator == nil, !ugoiraIsScrubbing else {
                return false
            }
            if let currentPage = currentPageController, currentPage.isZoomedIn {
                return false
            }
            return true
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
                dismiss(animated: true)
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

    @objc private func handleRightEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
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
            let shouldDismiss = pan.state == .ended && (absDx > view.bounds.width * 0.28 || velocity.x < -650)
            if shouldDismiss {
                UIView.animate(springDuration: 0.26, bounce: 0.0) {
                    self.pageVC.view.transform = CGAffineTransform(translationX: -self.view.bounds.width, y: 0)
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
        }
        let memObs = center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.ugoiraPlayer?.handleMemoryWarning()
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
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isViewCurrentlyVisible = true
        becomeFirstResponder()
        syncUgoiraPlaybackState()
        showMangaTipIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isViewCurrentlyVisible = false
        pauseUgoiraForLifecycle()
        mangaTipDismissWorkItem?.cancel()
        mangaTipDismissWorkItem = nil
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent {
            releaseUgoiraResources()
            for child in pageVC.viewControllers ?? [] {
                (child as? ZoomableImagePageController)?.releaseResourcesOnDismiss()
            }
        }
    }

    override var keyCommands: [UIKeyCommand]? {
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

            hdButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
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
        configureActionButton(bookmarkButton, symbol: "heart", label: l10n("bookmark", fallback: "收藏"), action: #selector(handleBookmark))
        configureActionButton(shareButton, symbol: "square.and.arrow.up", label: l10n("share", fallback: "分享"), action: nil)
        shareButton.showsMenuAsPrimaryAction = true
        rebuildShareMenu()

        [saveButton, bookmarkButton, shareButton].forEach { bottomStack.addArrangedSubview($0) }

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
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
        if let action {
            button.addTarget(self, action: action, for: .touchUpInside)
        }
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 46),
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
        mangaTipPill.alpha = 0
        mangaTipPill.transform = CGAffineTransform(translationX: 0, y: -8).scaledBy(x: 0.94, y: 0.94)

        UIView.animate(springDuration: 0.36, bounce: 0.16) {
            self.mangaTipPill.alpha = 1
            self.mangaTipPill.transform = .identity
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.dismissMangaTip(animated: true)
        }
        mangaTipDismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: workItem)
    }

    private func dismissMangaTip(animated: Bool) {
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
        ugoiraPlayPauseButton.translatesAutoresizingMaskIntoConstraints = false
        ugoiraPlayPauseButton.accessibilityLabel = l10n("play_pause", fallback: "播放或暂停")
        ugoiraPlayPauseButton.addTarget(self, action: #selector(handleUgoiraTogglePlay), for: .touchUpInside)

        ugoiraSlider.translatesAutoresizingMaskIntoConstraints = false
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
            if !self.ugoiraIsScrubbing {
                self.ugoiraSlider.value = Float(index)
            }
            self.ugoiraFrameLabel.text = "\(index + 1) / \(total)"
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

    @objc private func handleUgoiraTogglePlay() {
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

    private func updatePageIndicator() {
        pagePill.isHidden = pages.count <= 1
        pageLabel.text = "\(currentIndex + 1) / \(max(1, pages.count))"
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

    private func toggleChrome() {
        chromeVisible.toggle()
        if !chromeVisible {
            dismissMangaTip(animated: true)
        }
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.topBar.alpha = self.chromeVisible ? 1 : 0
            self.bottomBar.alpha = self.chromeVisible ? 1 : 0
            if self.isUgoira {
                self.ugoiraBar.alpha = self.chromeVisible ? 1 : 0
            }
            self.setNeedsStatusBarAppearanceUpdate()
        }
    }

    // MARK: - Actions

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleToggleHD() {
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

    /// Synchronizes the heart icon when an asynchronous bookmark request confirms or rolls back.
    func syncBookmarkedState(_ bookmarked: Bool) {
        guard isBookmarked != bookmarked else { return }
        isBookmarked = bookmarked
        updateBookmarkAppearance()
    }

    @objc private func handleSave() {
        PixAPHaptics.impact(.medium)
        callbacks.onSavePage(currentIndex)
    }

    @objc private func handleBookmark() {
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

    @objc private func handleShare() {
        callbacks.onSharePage(currentIndex, shareButton)
    }

    @objc private func handleCopyImage() {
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

    @objc private func handleLeftArrowKey() {
        let targetIndex = isMangaRTL ? (currentIndex + 1) : (currentIndex - 1)
        guard let targetVC = makePageController(at: targetIndex) else { return }
        currentIndex = targetIndex
        pageVC.setViewControllers([targetVC], direction: .reverse, animated: true)
        updatePageIndicator()
    }

    @objc private func handleRightArrowKey() {
        let targetIndex = isMangaRTL ? (currentIndex - 1) : (currentIndex + 1)
        guard let targetVC = makePageController(at: targetIndex) else { return }
        currentIndex = targetIndex
        pageVC.setViewControllers([targetVC], direction: .forward, animated: true)
        updatePageIndicator()
    }

    // MARK: - UIPageViewControllerDataSource & Delegate

    private func makePageController(at index: Int) -> ZoomableImagePageController? {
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
                (previous as? ZoomableImagePageController)?.cancelPendingLoads()
            }
        }
        guard completed,
              let current = pageViewController.viewControllers?.first as? ZoomableImagePageController else {
            return
        }
        currentIndex = current.pageIndex
        updatePageIndicator()
    }
}

// MARK: - Single Zoomable Page

private final class ZoomableImagePageController: UIViewController,
    UIScrollViewDelegate,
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

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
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
    private var loadGeneration: UInt64 = 0
    private var hasTargetImage = false
    private var hasUgoiraFrame = false
    private var baseFittedSize: CGSize = .zero
    private var lastLayoutBoundsSize: CGSize = .zero
    private var needsLayoutToFitOnZoomReset = false

    var isZoomedIn: Bool { scrollView.zoomScale > 1.05 }
    var isAtMinimumZoom: Bool { scrollView.zoomScale <= scrollView.minimumZoomScale + 0.02 }
    var currentDisplayedImage: UIImage? { imageView.image }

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
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 4.0
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(scrollView)

        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = true
        imageView.addInteraction(UIContextMenuInteraction(delegate: self))
        scrollView.addSubview(imageView)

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
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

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
        imageToken = nil
        fallbackToken = nil
    }

    func releaseResourcesOnDismiss() {
        cancelPendingLoads()
        hideProgressIndicator(animated: false)
        initialUgoiraFrame = nil
        imageView.image = nil
        hasTargetImage = false
        hasUgoiraFrame = false
        baseFittedSize = .zero
        lastLayoutBoundsSize = .zero
        needsLayoutToFitOnZoomReset = false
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

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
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
            return UIMenu(title: "", children: [saveAction, copyAction, reverseSearchAction])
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

    private func loadImage() {
        guard !isUgoiraMode, !hasUgoiraFrame else { return }
        loadGeneration &+= 1
        let gen = loadGeneration
        NativeArtworkImageLoader.shared.cancel(imageToken)
        NativeArtworkImageLoader.shared.cancel(fallbackToken)
        imageToken = nil
        fallbackToken = nil
        hasTargetImage = false

        let targetPath = preferOriginal ? (page.originalPath ?? page.previewPath) : (page.previewPath ?? page.originalPath)
        let targetUrl = preferOriginal ? (page.originalUrl ?? page.previewUrl) : (page.previewUrl ?? page.originalUrl)

        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: targetPath, url: targetUrl) {
            hasTargetImage = true
            imageView.image = cached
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
        if let preview = NativeArtworkImageLoader.shared.cachedBestAvailableImage(path: page.previewPath, url: page.previewUrl)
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
                }
            } else {
                self.hideProgressIndicator(animated: true)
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
    }

    private var currentCoverScale: CGFloat {
        let boundsSize = scrollView.bounds.size
        guard boundsSize.width > 0, boundsSize.height > 0 else { return 1.0 }
        let fitted = (baseFittedSize.width > 0 && baseFittedSize.height > 0)
            ? baseFittedSize
            : imageView.bounds.size
        guard fitted.width > 0, fitted.height > 0 else { return 1.0 }
        return max(boundsSize.width / fitted.width, boundsSize.height / fitted.height)
    }

    private func centerImage() {
        let boundsSize = scrollView.bounds.size
        var frameToCenter = imageView.frame
        frameToCenter.origin.x = frameToCenter.width < boundsSize.width
            ? (boundsSize.width - frameToCenter.width) / 2 : 0
        frameToCenter.origin.y = frameToCenter.height < boundsSize.height
            ? (boundsSize.height - frameToCenter.height) / 2 : 0
        imageView.frame = frameToCenter
    }

    private func applyPendingLayoutToFitOnZoomReset() {
        needsLayoutToFitOnZoomReset = false
        if abs(scrollView.zoomScale - scrollView.minimumZoomScale) > 0.0001 {
            scrollView.zoomScale = scrollView.minimumZoomScale
        }
        layoutImageToFit()
        scrollView.contentOffset = .zero
    }

    @objc private func handleSingleTap() {
        onSingleTap?()
    }

    // 用户决策：大图查看器双击三段缩放：首次充满屏幕（cover）→ 再次放大 → 第三次恢复初始完整适配。
    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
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
    }
}
