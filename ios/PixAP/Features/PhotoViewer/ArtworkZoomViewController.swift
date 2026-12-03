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

        init(
            onSavePage: @escaping (_ pageIndex: Int) -> Void,
            onToggleBookmark: @escaping () -> Bool,
            onSharePage: @escaping (_ pageIndex: Int, _ sourceView: UIView) -> Void,
            onCopyPage: ((_ pageIndex: Int) -> Void)? = nil
        ) {
            self.onSavePage = onSavePage
            self.onToggleBookmark = onToggleBookmark
            self.onSharePage = onSharePage
            self.onCopyPage = onCopyPage
        }
    }

    private let pages: [ArtworkDetailPayload.PageImage]
    private var currentIndex: Int
    private var preferOriginal: Bool
    private let hideHDToggle: Bool
    private var isBookmarked: Bool
    private let callbacks: Callbacks

    private let pageVC: UIPageViewController
    private var rightEdgePan: UIScreenEdgePanGestureRecognizer?
    private var settingsObserver: NSObjectProtocol?
    private let topBar = UIView()
    private let closeButton = UIButton(type: .system)
    private let pagePill = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let pageLabel = UILabel()
    private let hdButton = UIButton(type: .system)

    private let bottomBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let bottomStack = UIStackView()
    private let saveButton = UIButton(type: .system)
    private let bookmarkButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)

    private var chromeVisible = true
    override var prefersStatusBarHidden: Bool { !chromeVisible }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }

    init(
        pages: [ArtworkDetailPayload.PageImage],
        initialIndex: Int,
        isBookmarked: Bool,
        preferOriginal: Bool = false,
        hideHDToggle: Bool = false,
        callbacks: Callbacks
    ) {
        self.pages = pages
        self.currentIndex = min(max(0, initialIndex), max(0, pages.count - 1))
        self.isBookmarked = isBookmarked
        self.preferOriginal = preferOriginal || hideHDToggle
        self.hideHDToggle = hideHDToggle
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
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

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
        buildBottomBar()
        installRightEdgeDismissGesture()
        updatePageIndicator()
        updateHDAppearance()
        updateBookmarkAppearance()

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.rightEdgePan?.isEnabled = PixAPRuntime.shared.settings.artworkRightEdgeBack
            self.rebuildShareMenu()
        }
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
            if let currentPage = pageVC.viewControllers?.first as? ZoomableImagePageController,
               currentPage.isZoomedIn {
                return false
            }
            return true
        }
        return true
    }

    @objc private func handleRightEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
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
            let chromeAlpha = chromeVisible ? max(0, 1 - progress * 2.0) : 0
            topBar.alpha = chromeAlpha
            bottomBar.alpha = chromeAlpha
            view.backgroundColor = UIColor.black.withAlphaComponent(max(0, 1 - progress * 1.1))

        case .ended, .cancelled:
            if absDx > view.bounds.width * 0.28 || velocity.x < -650 {
                UIView.animate(springDuration: 0.26, bounce: 0.0) {
                    self.pageVC.view.transform = CGAffineTransform(translationX: -self.view.bounds.width, y: 0)
                    self.pageVC.view.alpha = 0.2
                    self.topBar.alpha = 0
                    self.bottomBar.alpha = 0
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
                    self.view.backgroundColor = .black
                }
            }
        default:
            break
        }
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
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
            commands.append(
                UIKeyCommand(
                    title: l10n("previous_page", fallback: "上一页"),
                    action: #selector(handlePreviousPageKey),
                    input: UIKeyCommand.inputLeftArrow,
                    modifierFlags: []
                )
            )
            commands.append(
                UIKeyCommand(
                    title: l10n("next_page", fallback: "下一页"),
                    action: #selector(handleNextPageKey),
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
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.topBar.alpha = self.chromeVisible ? 1 : 0
            self.bottomBar.alpha = self.chromeVisible ? 1 : 0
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
        if let current = pageVC.viewControllers?.first as? ZoomableImagePageController {
            current.setPreferOriginal(preferOriginal)
        }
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
            ?? (pageVC.viewControllers?.first as? ZoomableImagePageController)?.currentDisplayedImage {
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

    @objc private func handlePreviousPageKey() {
        let targetIndex = currentIndex - 1
        guard let targetVC = makePageController(at: targetIndex) else { return }
        currentIndex = targetIndex
        pageVC.setViewControllers([targetVC], direction: .reverse, animated: true)
        updatePageIndicator()
    }

    @objc private func handleNextPageKey() {
        let targetIndex = currentIndex + 1
        guard let targetVC = makePageController(at: targetIndex) else { return }
        currentIndex = targetIndex
        pageVC.setViewControllers([targetVC], direction: .forward, animated: true)
        updatePageIndicator()
    }

    // MARK: - UIPageViewControllerDataSource & Delegate

    private func makePageController(at index: Int) -> ZoomableImagePageController? {
        guard pages.indices.contains(index) else { return nil }
        let vc = ZoomableImagePageController(
            page: pages[index],
            pageIndex: index,
            preferOriginal: preferOriginal
        )
        vc.onSingleTap = { [weak self] in self?.toggleChrome() }
        return vc
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerBefore viewController: UIViewController
    ) -> UIViewController? {
        guard let current = viewController as? ZoomableImagePageController else { return nil }
        return makePageController(at: current.pageIndex - 1)
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        viewControllerAfter viewController: UIViewController
    ) -> UIViewController? {
        guard let current = viewController as? ZoomableImagePageController else { return nil }
        return makePageController(at: current.pageIndex + 1)
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        guard completed,
              let current = pageViewController.viewControllers?.first as? ZoomableImagePageController else {
            return
        }
        currentIndex = current.pageIndex
        updatePageIndicator()
    }
}

// MARK: - Single Zoomable Page

private final class ZoomableImagePageController: UIViewController, UIScrollViewDelegate {
    let pageIndex: Int
    private let page: ArtworkDetailPayload.PageImage
    private var preferOriginal: Bool
    var onSingleTap: (() -> Void)?

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let progressBar = NonLinearHorizontalProgressBar(style: .viewer)
    private var progressCenterYConstraint: NSLayoutConstraint!
    private var progressBottomConstraint: NSLayoutConstraint!
    private var imageToken: UUID?
    private var fallbackToken: UUID?
    private var hasTargetImage = false

    var isZoomedIn: Bool { scrollView.zoomScale > 1.05 }
    var currentDisplayedImage: UIImage? { imageView.image }

    init(page: ArtworkDetailPayload.PageImage, pageIndex: Int, preferOriginal: Bool) {
        self.page = page
        self.pageIndex = pageIndex
        self.preferOriginal = preferOriginal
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
        scrollView.addSubview(imageView)

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.isHidden = true
        view.addSubview(progressBar)

        progressCenterYConstraint = progressBar.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        progressBottomConstraint = progressBar.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor,
            constant: -78
        )
        progressBottomConstraint.isActive = false

        NSLayoutConstraint.activate([
            progressBar.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            progressBar.widthAnchor.constraint(equalToConstant: 112),
            progressBar.heightAnchor.constraint(equalToConstant: 3.5),
            progressCenterYConstraint,
        ])

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        loadImage()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if scrollView.zoomScale == 1.0 {
            layoutImageToFit()
        } else {
            centerImage()
        }
    }

    func setPreferOriginal(_ prefer: Bool) {
        guard prefer != preferOriginal else { return }
        preferOriginal = prefer
        loadImage()
    }

    private func updateProgressBarPlacement(hasPreviewImage: Bool) {
        progressCenterYConstraint.isActive = !hasPreviewImage
        progressBottomConstraint.isActive = hasPreviewImage
    }

    private func loadImage() {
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
            progressBar.stopAnimating(animated: false)
            layoutImageToFit()
            return
        }

        // Frame-0 cached preview immediately so there is never a black flash.
        if let preview = NativeArtworkImageLoader.shared.cachedImage(path: page.previewPath, url: page.previewUrl)
            ?? NativeArtworkImageLoader.shared.cachedImage(path: page.lowPreviewPath, url: page.lowPreviewUrl) {
            imageView.image = preview
            layoutImageToFit()
        }

        let hasPreview = imageView.image != nil
        updateProgressBarPlacement(hasPreviewImage: hasPreview)
        progressBar.startAnimating()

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
                    guard let self, !self.hasTargetImage, let quickImage else { return }
                    self.imageView.setArtworkImage(quickImage, animated: true)
                    if self.scrollView.zoomScale == 1.0 {
                        self.layoutImageToFit()
                    }
                    self.updateProgressBarPlacement(hasPreviewImage: true)
                }
            }
        }

        imageToken = NativeArtworkImageLoader.shared.loadImage(
            path: targetPath,
            url: targetUrl,
            priority: true
        ) { [weak self] image in
            guard let self else { return }
            self.hasTargetImage = true
            self.progressBar.stopAnimating(animated: true)
            guard let image else { return }
            self.imageView.setArtworkImage(image, animated: true)
            if self.scrollView.zoomScale == 1.0 {
                self.layoutImageToFit()
            }
        }
    }

    private func layoutImageToFit() {
        let boundsSize = scrollView.bounds.size
        guard boundsSize.width > 0, boundsSize.height > 0 else { return }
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
        imageView.frame = CGRect(
            x: (boundsSize.width - targetWidth) / 2,
            y: (boundsSize.height - targetHeight) / 2,
            width: targetWidth,
            height: targetHeight
        )
        scrollView.contentSize = imageView.frame.size
        centerImage()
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

    @objc private func handleSingleTap() {
        onSingleTap?()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1.05 {
            UIView.animate(springDuration: 0.34, bounce: 0.08) {
                self.scrollView.zoomScale = 1.0
                self.centerImage()
            }
        } else {
            let point = gesture.location(in: imageView)
            let targetScale: CGFloat = 2.5
            let width = scrollView.bounds.width / targetScale
            let height = scrollView.bounds.height / targetScale
            let rect = CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
            UIView.animate(springDuration: 0.36, bounce: 0.12) {
                self.scrollView.zoom(to: rect, animated: false)
                self.centerImage()
            }
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerImage()
    }
}
