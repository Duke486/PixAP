import CoreText
import ImageIO
import PixAPCore
import UIKit
import Vision

// MARK: - On-Device Vision OCR & Speech-Bubble Clustering

private final class OCRPassthroughContainerView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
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
        let bounds = view.bounds.width > 20
            ? view.bounds.size
            : (view.window?.bounds.size ?? view.window?.windowScene?.screen.bounds.size ?? CGSize(width: 430, height: 932))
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
