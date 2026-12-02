import Flutter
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
    UIGestureRecognizerDelegate {

    private var items: [ArtworkCardItem]
    private var currentIndex: Int
    private let nsfwMode: String
    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private weak var zoomSource: ArtworkZoomSourceProviding?

    private let pageVC: UIPageViewController
    private var pullDownPan: UIPanGestureRecognizer?
    private var leftEdgePan: UIScreenEdgePanGestureRecognizer?
    private var rightEdgePan: UIScreenEdgePanGestureRecognizer?
    var zoomAnchorCoordinator: FlutterZoomAnchorCoordinator?
    var zoomAnchorCleanup: (() -> Void)?

    deinit {
        if let coord = zoomAnchorCoordinator {
            zoomAnchorCoordinator = nil
            DispatchQueue.main.async { coord.cleanup() }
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

    init(
        items: [ArtworkCardItem],
        initialIndex: Int,
        nsfwMode: String,
        messenger: FlutterBinaryMessenger,
        zoomSource: ArtworkZoomSourceProviding?
    ) {
        self.items = items
        self.currentIndex = min(max(0, initialIndex), max(0, items.count - 1))
        self.nsfwMode = nsfwMode
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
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
        view.backgroundColor = .systemGroupedBackground

        addChild(pageVC)
        pageVC.view.frame = view.bounds
        pageVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pageVC.dataSource = self
        pageVC.delegate = self
        view.addSubview(pageVC.view)
        pageVC.didMove(toParent: self)

        if let first = makeDetailController(at: currentIndex) {
            pageVC.setViewControllers([first], direction: .forward, animated: false)
        }

        // When opened without UIKit `.zoom` transition (e.g. from Flutter QuickView / Search Results),
        // install native interactive pull-down & left/right screen-edge swipe-back gestures so
        // dismissal is always fluid and responsive.
        if preferredTransition == nil {
            installFallbackInteractiveDismissGestures()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        zoomAnchorCoordinator?.setAnchorHidden(true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard isBeingDismissed else { return }
        zoomAnchorCoordinator?.beginDismissScrollTracking()
        if let tc = transitionCoordinator {
            tc.animate(alongsideTransition: nil) { [weak self] context in
                guard let self else { return }
                if context.isCancelled {
                    self.zoomAnchorCoordinator?.cancelDismissScrollTracking()
                } else {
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
            performZoomAnchorCleanup()
        }
    }

    private func performZoomAnchorCleanup() {
        if let coord = zoomAnchorCoordinator {
            zoomAnchorCoordinator = nil
            coord.cleanup()
        }
        if let cleanup = zoomAnchorCleanup {
            zoomAnchorCleanup = nil
            cleanup()
        }
    }

    private func installFallbackInteractiveDismissGestures() {
        let downPan = UIPanGestureRecognizer(target: self, action: #selector(handleFallbackDismissPan(_:)))
        downPan.delegate = self
        view.addGestureRecognizer(downPan)
        pullDownPan = downPan

        let leftEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleFallbackEdgePan(_:)))
        leftEdge.edges = .left
        leftEdge.delegate = self
        view.addGestureRecognizer(leftEdge)
        leftEdgePan = leftEdge

        let rightEdge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleFallbackEdgePan(_:)))
        rightEdge.edges = .right
        rightEdge.delegate = self
        view.addGestureRecognizer(rightEdge)
        rightEdgePan = rightEdge

        // Let screen-edge back gestures win over UIPageViewController's horizontal paging scroll view.
        for subview in pageVC.view.subviews {
            if let sv = subview as? UIScrollView {
                sv.panGestureRecognizer.require(toFail: leftEdge)
                sv.panGestureRecognizer.require(toFail: rightEdge)
            }
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pullDownPan, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            guard activeDetailController?.isScrolledToTop == true else { return false }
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
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === pullDownPan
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
            view.backgroundColor = UIColor.systemGroupedBackground.withAlphaComponent(max(0, 1 - progress * 1.15))

        case .ended, .cancelled:
            if dy > 110 || velocity.y > 750 {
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
                    self.view.backgroundColor = .systemGroupedBackground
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
            view.backgroundColor = UIColor.systemGroupedBackground.withAlphaComponent(max(0, 1 - progress * 1.1))

        case .ended, .cancelled:
            let fast = isLeft ? velocity.x > 650 : velocity.x < -650
            if absDx > view.bounds.width * 0.28 || fast {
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
                    self.view.backgroundColor = .systemGroupedBackground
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
    }

    private func makeDetailController(at index: Int) -> ArtworkDetailViewController? {
        guard items.indices.contains(index) else { return nil }
        return ArtworkDetailViewController(
            card: items[index],
            nsfwMode: nsfwMode,
            messenger: messenger,
            channel: channel,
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
                let old = self.items[idx]
                self.items[idx] = ArtworkCardItem(
                    id: old.id,
                    title: old.title,
                    authorName: old.authorName,
                    authorId: old.authorId,
                    imagePath: old.imagePath,
                    imageUrl: old.imageUrl,
                    width: old.width,
                    height: old.height,
                    pageCount: old.pageCount,
                    isBookmarked: bookmarked,
                    isAI: old.isAI,
                    isUgoira: old.isUgoira,
                    isMuted: old.isMuted,
                    isNsfw: old.isNsfw,
                    tags: old.tags
                )
            }
        )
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
            messenger: messenger,
            zoomSource: nil
        )
        pager.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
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
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        guard completed,
              let detail = pageViewController.viewControllers?.first as? ArtworkDetailViewController,
              let idx = items.firstIndex(where: { $0.id == detail.artworkID }) else {
            return
        }
        currentIndex = idx
        if idx >= items.count - 3 {
            zoomSource?.requestMoreArtworksForPager()
        }
    }
}

/// Hosts a transient native anchor container (`UIImageView` + `NsfwStarMaskView`)
/// positioned directly inside `FlutterViewController.view` at the exact screen-space
/// rect of a tapped Flutter `IllustCard`, giving Search Results, Dynamic Feed, and
/// Bookmarks the identical iOS 26/27 `.zoom` open & interactive-dismiss transition
/// as native Home/Ranking feeds without leaking unmasked NSFW frames or freezing in
/// place if the user immediately scrolls the Flutter feed during the spring settle tail.
final class FlutterZoomAnchorCoordinator: NSObject, UIGestureRecognizerDelegate {
    private weak var hostView: UIView?
    private let itemsByID: [Int: ArtworkCardItem]
    private let sourceRects: [Int: CGRect]
    private let nsfwMode: String
    private let anchorContainer = UIView()
    private let anchorImageView = UIImageView()
    private let nsfwOverlay = NsfwStarMaskView()
    private var dismissScrollPan: UIPanGestureRecognizer?
    private var loadToken: UUID?
    private var isCleanedUp = false
    private var dismissedByUserScroll = false

    init(
        hostView: UIView,
        initialID: Int,
        items: [ArtworkCardItem],
        sourceRects: [Int: CGRect],
        cornerRadius: CGFloat,
        nsfwMode: String
    ) {
        self.hostView = hostView
        var byID: [Int: ArtworkCardItem] = [:]
        for item in items {
            byID[item.id] = item
        }
        self.itemsByID = byID
        self.sourceRects = sourceRects
        self.nsfwMode = nsfwMode
        super.init()

        anchorContainer.clipsToBounds = true
        anchorContainer.isUserInteractionEnabled = false
        anchorContainer.backgroundColor = .clear
        anchorContainer.layer.cornerRadius = cornerRadius
        anchorContainer.layer.cornerCurve = .continuous
        anchorContainer.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]

        anchorImageView.contentMode = .scaleAspectFill
        anchorImageView.clipsToBounds = true
        anchorImageView.isUserInteractionEnabled = false
        anchorImageView.backgroundColor = .clear
        anchorImageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        anchorContainer.addSubview(anchorImageView)

        nsfwOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        anchorContainer.addSubview(nsfwOverlay)

        if let initialRect = sourceRects[initialID] {
            anchorContainer.frame = initialRect
            anchorImageView.frame = anchorContainer.bounds
            nsfwOverlay.frame = anchorContainer.bounds
            applyMedia(for: initialID)
            hostView.addSubview(anchorContainer)
        }
    }

    func setAnchorHidden(_ hidden: Bool) {
        guard !isCleanedUp else { return }
        anchorContainer.isHidden = hidden
    }

    func beginDismissScrollTracking() {
        guard !isCleanedUp, let hostView, dismissScrollPan == nil else { return }
        dismissedByUserScroll = false
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleHostScrollDuringDismiss(_:)))
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        pan.delegate = self
        hostView.addGestureRecognizer(pan)
        dismissScrollPan = pan
    }

    func cancelDismissScrollTracking() {
        removeDismissScrollTracker()
        guard !isCleanedUp else { return }
        dismissedByUserScroll = false
        anchorContainer.transform = .identity
        anchorContainer.alpha = 1
        anchorContainer.isHidden = true
    }

    private func removeDismissScrollTracker() {
        if let pan = dismissScrollPan {
            pan.view?.removeGestureRecognizer(pan)
            dismissScrollPan = nil
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @objc private func handleHostScrollDuringDismiss(_ pan: UIPanGestureRecognizer) {
        guard !isCleanedUp, let hostView else { return }
        let ty = pan.translation(in: hostView).y
        switch pan.state {
        case .began, .changed:
            guard abs(ty) > 2 else { return }
            // Keep the anchor moving in lockstep with the user's scroll and fade it out
            // immediately so it never hangs statically over the scrolled Flutter list.
            anchorContainer.transform = CGAffineTransform(translationX: 0, y: ty)
            if !dismissedByUserScroll {
                dismissedByUserScroll = true
                UIView.animate(withDuration: 0.06, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.anchorContainer.alpha = 0
                }
            }
        default:
            break
        }
    }

    func sourceView(for artworkID: Int) -> UIView? {
        guard !isCleanedUp,
              let hostView,
              hostView.window != nil,
              let rect = sourceRects[artworkID],
              rect.width >= 8,
              rect.height >= 8 else {
            return nil
        }
        UIView.performWithoutAnimation {
            if anchorContainer.superview !== hostView {
                hostView.addSubview(anchorContainer)
            }
            anchorContainer.isHidden = false
            anchorContainer.alpha = dismissedByUserScroll ? 0 : 1
            anchorContainer.transform = .identity
            anchorContainer.frame = rect
            anchorImageView.frame = anchorContainer.bounds
            nsfwOverlay.frame = anchorContainer.bounds
            applyMedia(for: artworkID)
        }
        return anchorContainer
    }

    private func applyMedia(for artworkID: Int) {
        NativeArtworkImageLoader.shared.cancel(loadToken)
        loadToken = nil
        guard let item = itemsByID[artworkID] else {
            anchorImageView.image = nil
            nsfwOverlay.reset()
            return
        }

        let effectiveMode = item.nsfw ? nsfwMode : "show"
        let replacesArtwork = effectiveMode == "replace"
        let needsBlur = effectiveMode == "mask"
        anchorImageView.isHidden = replacesArtwork
        nsfwOverlay.apply(mode: effectiveMode, seed: item.id)

        guard !replacesArtwork else {
            anchorImageView.image = nil
            return
        }

        if let immediate = NativeArtworkImageLoader.shared.cachedOrLocalImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur
        ) {
            anchorImageView.image = immediate
            return
        }
        loadToken = NativeArtworkImageLoader.shared.loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            priority: true
        ) { [weak self] img in
            guard let self, !self.isCleanedUp, let img else { return }
            self.anchorImageView.image = img
        }
    }

    func cleanup() {
        guard !isCleanedUp else { return }
        isCleanedUp = true
        removeDismissScrollTracker()
        NativeArtworkImageLoader.shared.cancel(loadToken)
        loadToken = nil
        anchorContainer.removeFromSuperview()
    }
}
