import UIKit

/// Native Apple-first artwork detail screen.
///
/// - Never shows an NSFW mask on the main artwork pages.
/// - On iPad: artwork renders at its exact known aspect ratio immediately on frame 0
///   (zero 1-2s delay), flush to left edge and right divider; short single-page works
///   vertically center, multi-page or tall works align flush to `y = 0`.
/// - Multi-page artworks have `0pt` page spacing and dynamically adapt every page's
///   aspect ratio to its actual loaded image dimensions (never cropping page 2+ to
///   page 1's aspect ratio).
/// - Progressive quality loading: loads strictly one tier lower than user's chosen
///   detail quality (skipped if user selected the lowest tier) while concurrently
///   fetching the chosen quality in the background and smoothly replacing it.
/// - Even unloaded pages can be tapped to open the full-screen zoom viewer.
/// - Dynamic theme palette extracted off-main-thread from page 0 harmonizes the info
///   card, author bar, follow button, and tag pills in both Light and Dark mode.
/// - On iPhone: top bar includes the quick Jump-to-Info / Back-to-Top Liquid Glass
///   button (hidden when already at top and info is visible on screen).
/// - Related works show a GPU shimmer skeleton while loading and a subtle
///   `———— 暂无 ————` empty indicator when no recommendations exist, with zero
///   bottom-scroll twitching.
final class ArtworkDetailViewController: UIViewController, UIScrollViewDelegate {

    private struct RelatedResponsePayload: Decodable {
        let nextUrl: String?
        let items: [ArtworkCardItem]?
    }

    private enum RelatedLoadState {
        case loading
        case loaded
        case empty
    }

    private enum JumpButtonMode: Equatable {
        case hidden
        case toInfo
        case toTop
    }

    private enum PadLoadStage: Int {
        case stage1PrimaryPages = 1
        case stage2LeadRelated = 2
        case stage3FullViewport = 3
    }

    let artworkID: Int
    private let initialCard: ArtworkCardItem
    private let channel = NativeCoreService.shared
    private var detail: ArtworkDetailPayload
    private let onDismiss: () -> Void
    private let onDismissToHome: () -> Void
    private let onOpenRelated: (_ items: [ArtworkCardItem], _ index: Int, _ sourceView: @escaping (Int) -> UIView?) -> Void
    private let onBookmarkChanged: (Int, Bool) -> Void

    // Scroll containers (single-column on iPhone/compact, two-column gallery on iPad wide).
    // `DetailScrollView` yields downward pans at top-of-scroll so interactive pull-down dismiss
    // begins immediately without creating blank top bounce space.
    private let phoneScrollView = DetailScrollView()
    private let phoneContentStack = UIStackView()

    private let padSplitStack = UIStackView()
    private let padLeftContainer = UIView()
    private let padAmbientGlowView = UIImageView()
    private let padAmbientMaskLayer = CAGradientLayer()
    private let padLeftScroll = DetailScrollView()
    private let padDivider = UIView()
    private let padRightScroll = UIScrollView()
    private var isTwoColumnActive = false
    private var isPadVerticallyCentered = false
    private var padLoadStage: PadLoadStage = .stage1PrimaryPages
    private var padStageFallbackWorkItem: DispatchWorkItem?
    private var lastRelatedViewportY: CGFloat = -.greatestFiniteMagnitude
    private var activeMediaConstraints: [NSLayoutConstraint] = []
    private var activeDetailsConstraints: [NSLayoutConstraint] = []

    private let mediaStack = UIStackView()
    private let detailsStack = UIStackView()

    // Liquid Glass info module card (Author + Title + Meta + Caption + Tags)
    private let infoGlassCard = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let infoCardTintView = UIView()
    private let infoContentStack = UIStackView()

    // Per-page tracking for viewport-windowed progressive loading, dynamic aspect ratios, and eviction
    private var renderedPages: [ArtworkDetailPayload.PageImage] = []
    private var pageImageViews: [UIImageView] = []
    private var pageContainers: [Int: UIView] = [:]
    private var pageAspectConstraints: [Int: NSLayoutConstraint] = [:]
    private var pageLoadingBars: [Int: NonLinearHorizontalProgressBar] = [:]
    private var measuredPageRatios: [Int: CGFloat] = [:]
    private var pageLoadedTiers: [Int: Int] = [:] // 0: none, 1: cardThumb, 2: lowerTier, 3: targetTier
    private var pageLoadTokens: [Int: [UUID]] = [:]
    private var renderedPagesKey: String = ""
    private var lastViewportWindowY: CGFloat = -.greatestFiniteMagnitude
    private var wasInDetailsZone = false
    private var isJumpingToDetails = false
    private var lastInfoCardShadowSize: CGSize = .zero

    private weak var bottomEdgeReflectionView: UIImageView?
    private var bottomEdgeVisibleHeightConstraint: NSLayoutConstraint?

    // Dynamic theme palette extracted from page 0
    private var currentPalette: ArtworkDynamicPalette = .neutralDefault
    private var didExtractPalette = false

    // Separated token pools so refreshing media pages NEVER cancels avatar or related thumbnails
    private var mediaImageTokens: [UUID] = []
    private var avatarImageToken: UUID?

    private var ugoiraTimer: Timer?
    private var ugoiraImages: [UIImage] = []
    private var ugoiraDelays: [TimeInterval] = []
    private var ugoiraIndex = 0
    private var ugoiraPlaying = true
    private weak var ugoiraPlayBadge: UIButton?

    // Author / Info / Tags / Related views
    private let authorCard = UIView()
    private let authorAvatar = UIImageView()
    private let authorNameLabel = UILabel()
    private let followButton = UIButton(type: .system)
    private let titleHeaderRow = UIStackView()
    private let titleTextStack = UIStackView()
    private let titleLabel = UILabel()
    private let originalTitleLabel = UILabel()
    private let translationToggleButton = TranslationRevealAnimator.makeToggleButton(accessibilityLabel: "切换作品原文与译文")
    private let metaLabel = UILabel()
    private let captionLabel = UILabel()
    private let tagsContainer = TagWrapView()

    // AI Translation state
    private var showingOriginalTranslation = false
    private var translatedTitle: String?
    private var translatedCaption: String?
    private var aiTranslatedTags: [String: String] = [:]
    private var titleTranslationHandle: TranslationHandle?
    private var captionTranslationHandle: TranslationHandle?
    private var tagTranslationHandles: [TranslationHandle] = []
    private var translationStateObserver: NSObjectProtocol?
    private var lastTranslatedTitleSource = ""
    private var lastTranslatedCaptionSource = ""
    private var lastTranslatedTagKey = ""

    private let relatedHeaderLabel = UILabel()
    private let relatedSlotContainer = UIView()
    private weak var activeRelatedSlotView: UIView?
    private let relatedSkeletonView = RelatedSkeletonGridView()
    private let relatedEmptyView = RelatedEmptyStateView()
    private let relatedMasonryView = RelatedMasonryGridView()
    private var relatedState: RelatedLoadState = .loading
    private var relatedNextUrl: String?
    private var isLoadingMoreRelated = false

    // Floating top bar (left Back + right Quick Jump [iPhone] + More circular Liquid Glass buttons)
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let jumpButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    private var jumpButtonMode: JumpButtonMode = .hidden

    // Centered bottom floating Liquid Glass Action Bar
    private let bottomBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let bottomStack = UIStackView()
    private let bookmarkButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let commentBarButton = CommentCountBarButton()
    private let shareButton = UIButton(type: .system)
    private var bottomBarHidden = false
    private var lastPhoneScrollY: CGFloat = 0
    private var lastPadLeftScrollY: CGFloat = 0
    private var lastPadRightScrollY: CGFloat = 0
    private var didFetchDetail = false
    private var padCommentsSheetTransition: PadBottomGlassSheetTransition?

    init(
        card: ArtworkCardItem,
        nsfwMode: String,
        onDismiss: @escaping () -> Void,
        onDismissToHome: @escaping () -> Void,
        onOpenRelated: @escaping (_ items: [ArtworkCardItem], _ index: Int, _ sourceView: @escaping (Int) -> UIView?) -> Void,
        onBookmarkChanged: @escaping (Int, Bool) -> Void
    ) {
        self.artworkID = card.id
        self.initialCard = card
        self.detail = ArtworkDetailPayload.fromCard(card, nsfwMode: nsfwMode)
        self.onDismiss = onDismiss
        self.onDismissToHome = onDismissToHome
        self.onOpenRelated = onOpenRelated
        self.onBookmarkChanged = onBookmarkChanged
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        padStageFallbackWorkItem?.cancel()
        stopUgoira()
        mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        pageLoadTokens.values.flatMap { $0 }.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        NativeArtworkImageLoader.shared.cancel(avatarImageToken)
        titleTranslationHandle?.cancel()
        captionTranslationHandle?.cancel()
        tagTranslationHandles.forEach { $0.cancel() }
        if let observer = translationStateObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        // Pre-seed palette immediately if already cached for this artwork so frame 0 matches.
        if let cachedPalette = NativeArtworkImageLoader.shared.cachedArtworkPalette(cacheIdentifier: "\(artworkID)") {
            currentPalette = cachedPalette
            didExtractPalette = true
        }

        buildLayoutContainers()
        buildDetailsSection()
        buildFloatingTopBar()
        buildFloatingBottomBar()

        // Configure responsive layout FIRST so iPad enters two-column mode on frame 0
        // before rendering media pages (eliminates 1-2s initial layout/height delay).
        updateResponsiveLayout(force: true)
        renderMediaPages()
        renderDetails()
        applyDynamicPalette(animated: false)

        if isTwoColumnActive {
            view.layoutIfNeeded()
            updatePadLeftVerticalAlignment()
        }
        fetchFullDetail()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            applyDynamicPalette(animated: false)
            updatePadAmbientGlowVisibility(animated: false)
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLandscapeTopSafeInsetIfNeeded()
        updatePadLeftVerticalAlignment()
        updateJumpButtonState(animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateResponsiveLayout(force: false)
        applyLandscapeTopSafeInsetIfNeeded()
        updatePadLeftVerticalAlignment()
        if padAmbientGlowView.bounds.size != padAmbientMaskLayer.bounds.size {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            padAmbientMaskLayer.frame = padAmbientGlowView.bounds
            CATransaction.commit()
        }
        updateJumpButtonState(animated: false)
        let cardSize = infoGlassCard.bounds.size
        if cardSize.width > 1 && cardSize.height > 1 && cardSize != lastInfoCardShadowSize {
            lastInfoCardShadowSize = cardSize
            infoGlassCard.layer.shadowPath = UIBezierPath(
                roundedRect: infoGlassCard.bounds,
                cornerRadius: 24
            ).cgPath
        }
        updateVisibleMediaPages(force: false)
        updateVisibleRelatedCards(force: false)
        checkRelatedFillAndPagination()
    }

    /// Used by `ArtworkPagerViewController`'s interactive pull-down dismiss gesture.
    var isScrolledToTop: Bool {
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        return activeScroll.contentOffset.y <= -activeScroll.contentInset.top + 2.0
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopUgoira()
        cancelTranslations()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !ugoiraImages.isEmpty && ugoiraPlaying {
            scheduleNextUgoiraFrame()
        }
        updateJumpButtonState(animated: false)
        checkRelatedFillAndPagination()
        triggerDetailTranslationsIfNeeded()
    }

    // MARK: - Layout Setup

    private func buildLayoutContainers() {
        phoneScrollView.translatesAutoresizingMaskIntoConstraints = false
        phoneScrollView.alwaysBounceVertical = true
        phoneScrollView.showsHorizontalScrollIndicator = false
        phoneScrollView.contentInsetAdjustmentBehavior = .never
        phoneScrollView.delegate = self

        phoneContentStack.axis = .vertical
        phoneContentStack.alignment = .fill
        phoneContentStack.spacing = 0
        phoneContentStack.clipsToBounds = false
        phoneContentStack.translatesAutoresizingMaskIntoConstraints = false
        phoneScrollView.addSubview(phoneContentStack)

        padSplitStack.axis = .horizontal
        padSplitStack.alignment = .fill
        padSplitStack.distribution = .fill
        padSplitStack.spacing = 0
        padSplitStack.translatesAutoresizingMaskIntoConstraints = false

        padLeftContainer.backgroundColor = .systemGroupedBackground
        padLeftContainer.clipsToBounds = true
        padLeftContainer.translatesAutoresizingMaskIntoConstraints = false

        // YouTube Ambient Mode style softly diffused backdrop glow shown behind vertically
        // centered iPad artworks when their total height is shorter than the left viewport.
        padAmbientGlowView.contentMode = .scaleAspectFill
        padAmbientGlowView.clipsToBounds = true
        padAmbientGlowView.isUserInteractionEnabled = false
        padAmbientGlowView.alpha = 0
        padAmbientGlowView.isHidden = true
        padAmbientGlowView.translatesAutoresizingMaskIntoConstraints = false

        padAmbientMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        padAmbientMaskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        padAmbientMaskLayer.colors = [
            UIColor(white: 1, alpha: 0.24).cgColor,
            UIColor(white: 1, alpha: 0.78).cgColor,
            UIColor(white: 1, alpha: 1.0).cgColor,
            UIColor(white: 1, alpha: 1.0).cgColor,
            UIColor(white: 1, alpha: 0.78).cgColor,
            UIColor(white: 1, alpha: 0.24).cgColor,
        ]
        padAmbientMaskLayer.locations = [0.0, 0.16, 0.34, 0.66, 0.84, 1.0]
        padAmbientGlowView.layer.mask = padAmbientMaskLayer
        padLeftContainer.addSubview(padAmbientGlowView)

        padLeftScroll.alwaysBounceVertical = true
        padLeftScroll.showsHorizontalScrollIndicator = false
        padLeftScroll.showsVerticalScrollIndicator = false
        padLeftScroll.contentInsetAdjustmentBehavior = .never
        padLeftScroll.backgroundColor = .clear
        padLeftScroll.translatesAutoresizingMaskIntoConstraints = false
        padLeftScroll.delegate = self
        padLeftContainer.addSubview(padLeftScroll)

        padDivider.backgroundColor = UIColor.separator.withAlphaComponent(0.28)
        padDivider.translatesAutoresizingMaskIntoConstraints = false

        padRightScroll.alwaysBounceVertical = true
        padRightScroll.showsHorizontalScrollIndicator = false
        padRightScroll.showsVerticalScrollIndicator = false
        padRightScroll.contentInsetAdjustmentBehavior = .never
        padRightScroll.delegate = self

        padSplitStack.addArrangedSubview(padLeftContainer)
        padSplitStack.addArrangedSubview(padDivider)
        padSplitStack.addArrangedSubview(padRightScroll)

        // Zero spacing between consecutive pages so multi-page artworks sit 100% seamlessly flush.
        mediaStack.axis = .vertical
        mediaStack.alignment = .fill
        mediaStack.spacing = 0
        mediaStack.clipsToBounds = false
        mediaStack.translatesAutoresizingMaskIntoConstraints = false

        detailsStack.axis = .vertical
        detailsStack.alignment = .fill
        detailsStack.spacing = 18
        detailsStack.backgroundColor = .clear
        detailsStack.clipsToBounds = false
        detailsStack.isLayoutMarginsRelativeArrangement = true
        detailsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 112, trailing: 14)
        detailsStack.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(phoneScrollView)
        view.addSubview(padSplitStack)

        NSLayoutConstraint.activate([
            phoneScrollView.topAnchor.constraint(equalTo: view.topAnchor),
            phoneScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            phoneScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            phoneScrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            phoneContentStack.topAnchor.constraint(equalTo: phoneScrollView.contentLayoutGuide.topAnchor),
            phoneContentStack.leadingAnchor.constraint(equalTo: phoneScrollView.contentLayoutGuide.leadingAnchor),
            phoneContentStack.trailingAnchor.constraint(equalTo: phoneScrollView.contentLayoutGuide.trailingAnchor),
            phoneContentStack.bottomAnchor.constraint(equalTo: phoneScrollView.contentLayoutGuide.bottomAnchor),
            phoneContentStack.widthAnchor.constraint(equalTo: phoneScrollView.frameLayoutGuide.widthAnchor),

            padSplitStack.topAnchor.constraint(equalTo: view.topAnchor),
            padSplitStack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            padSplitStack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            padSplitStack.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            padLeftContainer.widthAnchor.constraint(equalTo: padSplitStack.widthAnchor, multiplier: 0.56),
            padAmbientGlowView.topAnchor.constraint(equalTo: padLeftContainer.topAnchor),
            padAmbientGlowView.leadingAnchor.constraint(equalTo: padLeftContainer.leadingAnchor),
            padAmbientGlowView.trailingAnchor.constraint(equalTo: padLeftContainer.trailingAnchor),
            padAmbientGlowView.bottomAnchor.constraint(equalTo: padLeftContainer.bottomAnchor),

            padLeftScroll.topAnchor.constraint(equalTo: padLeftContainer.topAnchor),
            padLeftScroll.leadingAnchor.constraint(equalTo: padLeftContainer.leadingAnchor),
            padLeftScroll.trailingAnchor.constraint(equalTo: padLeftContainer.trailingAnchor),
            padLeftScroll.bottomAnchor.constraint(equalTo: padLeftContainer.bottomAnchor),

            padDivider.widthAnchor.constraint(equalToConstant: 0.5),
        ])
    }

    private func resolvedContainerWidth() -> CGFloat {
        if view.bounds.width > 10 { return view.bounds.width }
        if let winW = view.window?.bounds.width, winW > 10 { return winW }
        if let sceneWinW = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.screen.bounds.width, sceneWinW > 10 {
            return sceneWinW
        }
        return UIDevice.current.isPadOrMac ? 1024 : 390
    }

    private func updateResponsiveLayout(force: Bool) {
        let shouldTwoColumn = resolvedContainerWidth() >= 760
        guard force || shouldTwoColumn != isTwoColumnActive else { return }
        let changed = shouldTwoColumn != isTwoColumnActive
        isTwoColumnActive = shouldTwoColumn

        NSLayoutConstraint.deactivate(activeMediaConstraints)
        NSLayoutConstraint.deactivate(activeDetailsConstraints)
        activeMediaConstraints.removeAll()
        activeDetailsConstraints.removeAll()
        phoneContentStack.removeArrangedSubview(mediaStack)
        phoneContentStack.removeArrangedSubview(detailsStack)
        mediaStack.removeFromSuperview()
        detailsStack.removeFromSuperview()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mediaStack.layer.transform = CATransform3DIdentity
        CATransaction.commit()
        wasInDetailsZone = false

        let topSafe = view.safeAreaInsets.top
        if shouldTwoColumn {
            phoneScrollView.isHidden = true
            padSplitStack.isHidden = false
            infoGlassCard.transform = .identity
            detailsStack.layer.zPosition = 0
            detailsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 18, leading: 16, bottom: 112, trailing: 16)
            bottomEdgeReflectionView?.isHidden = true
            bottomEdgeVisibleHeightConstraint?.constant = 0

            padRightScroll.contentInset = UIEdgeInsets(top: topSafe + 56, left: 0, bottom: 100, right: 0)

            padLeftScroll.addSubview(mediaStack)
            padRightScroll.addSubview(detailsStack)

            let mediaCs = [
                mediaStack.topAnchor.constraint(equalTo: padLeftScroll.contentLayoutGuide.topAnchor),
                mediaStack.leadingAnchor.constraint(equalTo: padLeftScroll.contentLayoutGuide.leadingAnchor),
                mediaStack.trailingAnchor.constraint(equalTo: padLeftScroll.contentLayoutGuide.trailingAnchor),
                mediaStack.bottomAnchor.constraint(equalTo: padLeftScroll.contentLayoutGuide.bottomAnchor),
                mediaStack.widthAnchor.constraint(equalTo: padLeftScroll.frameLayoutGuide.widthAnchor),
            ]
            let detailsCs = [
                detailsStack.topAnchor.constraint(equalTo: padRightScroll.contentLayoutGuide.topAnchor),
                detailsStack.leadingAnchor.constraint(equalTo: padRightScroll.contentLayoutGuide.leadingAnchor),
                detailsStack.trailingAnchor.constraint(equalTo: padRightScroll.contentLayoutGuide.trailingAnchor),
                detailsStack.bottomAnchor.constraint(equalTo: padRightScroll.contentLayoutGuide.bottomAnchor),
                detailsStack.widthAnchor.constraint(equalTo: padRightScroll.frameLayoutGuide.widthAnchor),
            ]
            NSLayoutConstraint.activate(mediaCs + detailsCs)
            activeMediaConstraints = mediaCs
            activeDetailsConstraints = detailsCs
            updatePadLeftVerticalAlignment()
        } else {
            padSplitStack.isHidden = true
            phoneScrollView.isHidden = false
            mediaStack.layer.zPosition = 0
            detailsStack.layer.zPosition = 20
            infoGlassCard.layer.zPosition = 30
            detailsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 112, trailing: 12)
            bottomEdgeReflectionView?.isHidden = false
            bottomEdgeVisibleHeightConstraint?.constant = 42
            applyLandscapeTopSafeInsetIfNeeded()
            phoneContentStack.addArrangedSubview(mediaStack)
            phoneContentStack.addArrangedSubview(detailsStack)
            phoneContentStack.setCustomSpacing(-42, after: mediaStack)
            phoneContentStack.bringSubviewToFront(detailsStack)
        }

        let targetCols = shouldTwoColumn ? 3 : 2
        relatedMasonryView.columns = targetCols
        relatedSkeletonView.columns = targetCols
        if changed && !(detail.related ?? []).isEmpty {
            renderRelatedArtworks()
        }
        updateJumpButtonState(animated: false)
    }

    private func resolvedRatioForPage(at index: Int, page: ArtworkDetailPayload.PageImage) -> CGFloat {
        if let measured = measuredPageRatios[index] {
            return measured
        }
        let raw = CGFloat(max(page.height, 1)) / CGFloat(max(page.width, 1))
        return min(max(raw, 0.22), 5.0)
    }

    /// On iPad, if the total height of all artwork pages is strictly smaller than
    /// `padLeftScroll.bounds.height`, vertically center the artwork; otherwise align
    /// flush to the very top of the screen (`top = 0`) with zero gap.
    private func updatePadLeftVerticalAlignment() {
        guard isTwoColumnActive else { return }
        let viewportW = padLeftScroll.bounds.width
        let viewportH = padLeftScroll.bounds.height
        guard viewportW > 10, viewportH > 10 else { return }

        let pages = detail.pages.isEmpty
            ? [ArtworkDetailPayload.PageImage(previewPath: nil, previewUrl: nil, originalPath: nil, originalUrl: nil, width: detail.width, height: detail.height)]
            : detail.pages

        // If the card already told us this is a multi-page artwork before `fetchFullDetail`
        // returns all page URLs, estimate using `expectedPageCount` so iPad aligns flush to
        // top on frame 0 instead of falsely centering page 1 and jumping 1-2s later.
        let expectedCount = max(pages.count, detail.expectedPageCount ?? 1)
        var totalMediaHeight: CGFloat = 0
        for (idx, p) in pages.enumerated() {
            let ratio = resolvedRatioForPage(at: idx, page: p)
            totalMediaHeight += viewportW * ratio
        }
        if expectedCount > pages.count, let firstPage = pages.first {
            let firstRatio = resolvedRatioForPage(at: 0, page: firstPage)
            totalMediaHeight += CGFloat(expectedCount - pages.count) * viewportW * firstRatio
        }

        let targetInset: UIEdgeInsets
        let centered = totalMediaHeight < viewportH - 12
        isPadVerticallyCentered = centered
        if totalMediaHeight < viewportH {
            let vPad = floor((viewportH - totalMediaHeight) / 2.0)
            targetInset = UIEdgeInsets(top: vPad, left: 0, bottom: vPad, right: 0)
            if padLeftScroll.alwaysBounceVertical {
                padLeftScroll.alwaysBounceVertical = false
            }
        } else {
            // Keep the bottom of the artwork column flush with the viewport edge (zero trailing blank gap).
            targetInset = .zero
            if !padLeftScroll.alwaysBounceVertical {
                padLeftScroll.alwaysBounceVertical = true
            }
        }

        if abs(padLeftScroll.contentInset.top - targetInset.top) > 0.5 ||
            abs(padLeftScroll.contentInset.bottom - targetInset.bottom) > 0.5 {
            let wasAtInitialTop = padLeftScroll.contentOffset.y <= -padLeftScroll.contentInset.top + 4
            padLeftScroll.contentInset = targetInset
            if wasAtInitialTop {
                padLeftScroll.contentOffset = CGPoint(x: 0, y: -targetInset.top)
            }
        }
        updatePadAmbientGlowVisibility(animated: false)
    }

    private func updatePadAmbientGlow(from image: UIImage, animated: Bool) {
        guard isTwoColumnActive else { return }
        if let cached = NativeArtworkImageLoader.shared.cachedAmbientBackdropGlow(cacheIdentifier: "\(artworkID)") {
            padAmbientGlowView.image = cached
            updatePadAmbientGlowVisibility(animated: animated)
            return
        }
        NativeArtworkImageLoader.shared.loadAmbientBackdropGlow(
            from: image,
            cacheIdentifier: "\(artworkID)"
        ) { [weak self] glow in
            guard let self, let glow else { return }
            self.padAmbientGlowView.image = glow
            self.updatePadAmbientGlowVisibility(animated: animated)
        }
    }

    private func updatePadAmbientGlowVisibility(animated: Bool) {
        let shouldShow = isTwoColumnActive && isPadVerticallyCentered && padAmbientGlowView.image != nil
        let targetAlpha: CGFloat = shouldShow
            ? (traitCollection.userInterfaceStyle == .dark ? 0.30 : 0.22)
            : 0.0
        if shouldShow && padAmbientGlowView.isHidden {
            padAmbientGlowView.alpha = 0
            padAmbientGlowView.isHidden = false
        }
        guard abs(padAmbientGlowView.alpha - targetAlpha) > 0.01 || (!shouldShow && !padAmbientGlowView.isHidden) else {
            return
        }
        if animated && !UIAccessibility.isReduceMotionEnabled && view.window != nil {
            UIView.animate(withDuration: 0.38, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.padAmbientGlowView.alpha = targetAlpha
            } completion: { _ in
                if !shouldShow && !self.isPadVerticallyCentered {
                    self.padAmbientGlowView.isHidden = true
                }
            }
        } else {
            padAmbientGlowView.alpha = targetAlpha
            padAmbientGlowView.isHidden = !shouldShow
        }
    }

    /// Clears the Dynamic Island / top safe area when the first page is a
    /// landscape illustration (`width > height`) on single-column layouts.
    private func applyLandscapeTopSafeInsetIfNeeded() {
        guard !isTwoColumnActive else { return }
        let isLandscape: Bool
        if let firstRatio = measuredPageRatios[0] {
            isLandscape = firstRatio < 0.99
        } else {
            let firstW = detail.pages.first?.width ?? detail.width
            let firstH = detail.pages.first?.height ?? detail.height
            isLandscape = firstW > firstH && firstH > 0
        }
        let topInset: CGFloat = isLandscape ? view.safeAreaInsets.top : 0
        if abs(phoneScrollView.contentInset.top - topInset) > 0.5 {
            let wasNearTop = !phoneScrollView.isDragging && !phoneScrollView.isDecelerating
                && phoneScrollView.contentOffset.y <= -phoneScrollView.contentInset.top + 4
            phoneScrollView.contentInset.top = topInset
            if wasNearTop {
                phoneScrollView.contentOffset = CGPoint(x: 0, y: -topInset)
            }
        }
    }

    // MARK: - Top & Bottom Floating Liquid Glass Chrome

    private func buildFloatingTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        configureTopCircleButton(backButton, symbol: "chevron.backward", label: "返回")
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        let longBack = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressBack(_:)))
        backButton.addGestureRecognizer(longBack)

        configureTopCircleButton(jumpButton, symbol: "chevron.down", label: "作品简介")
        jumpButton.addTarget(self, action: #selector(handleQuickJumpTap), for: .touchUpInside)
        jumpButton.alpha = 0
        jumpButton.isHidden = true

        configureTopCircleButton(moreButton, symbol: "ellipsis", label: "更多")
        moreButton.showsMenuAsPrimaryAction = true
        rebuildMoreMenu()

        topBar.addSubview(backButton)
        topBar.addSubview(jumpButton)
        topBar.addSubview(moreButton)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            moreButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            moreButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 44),
            moreButton.heightAnchor.constraint(equalToConstant: 44),

            jumpButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -8),
            jumpButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            jumpButton.widthAnchor.constraint(equalToConstant: 44),
            jumpButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    private func configureTopCircleButton(_ button: UIButton, symbol: String, label: String) {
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
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
    }

    /// iPhone top-bar quick jump button logic:
    /// - Hidden on iPad (two-column mode).
    /// - When at top AND info card is already visible inside the screen -> hidden.
    /// - When at top AND info card sits below the screen -> show downward arrow (jump to info).
    /// - When scrolled away from top -> show upward arrow (back to top).
    private func updateJumpButtonState(animated: Bool) {
        let nextMode: JumpButtonMode
        if isTwoColumnActive || view.bounds.height < 100 {
            nextMode = .hidden
        } else {
            let atTop = phoneScrollView.contentOffset.y <= -phoneScrollView.contentInset.top + 8
            if atTop {
                let infoTopInView = infoGlassCard.convert(CGPoint.zero, to: view).y
                let infoBelowScreen = infoTopInView > view.bounds.height - 44
                nextMode = infoBelowScreen ? .toInfo : .hidden
            } else {
                nextMode = .toTop
            }
        }

        guard nextMode != jumpButtonMode else { return }
        let wasHidden = jumpButtonMode == .hidden
        jumpButtonMode = nextMode

        switch nextMode {
        case .hidden:
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                    self.jumpButton.alpha = 0
                    self.jumpButton.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
                } completion: { _ in
                    if self.jumpButtonMode == .hidden {
                        self.jumpButton.isHidden = true
                    }
                }
            } else {
                jumpButton.alpha = 0
                jumpButton.transform = .identity
                jumpButton.isHidden = true
            }

        case .toInfo, .toTop:
            let symbol = nextMode == .toInfo ? "chevron.down" : "chevron.up"
            let label = nextMode == .toInfo ? "作品简介" : "返回顶部"
            var cfg = jumpButton.configuration ?? UIButton.Configuration.glass()
            cfg.image = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
            )
            jumpButton.configuration = cfg
            jumpButton.accessibilityLabel = label

            if wasHidden {
                jumpButton.isHidden = false
                if animated && !UIAccessibility.isReduceMotionEnabled {
                    jumpButton.alpha = 0
                    jumpButton.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
                    UIView.animate(springDuration: 0.28, bounce: 0.14) {
                        self.jumpButton.alpha = 1
                        self.jumpButton.transform = .identity
                    }
                } else {
                    jumpButton.alpha = 1
                    jumpButton.transform = .identity
                }
            }
        }
    }

    @objc private func handleQuickJumpTap() {
        guard !isTwoColumnActive else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        let reduceMotion = UIAccessibility.isReduceMotionEnabled

        switch jumpButtonMode {
        case .hidden:
            return
        case .toTop:
            let target = CGPoint(x: 0, y: -phoneScrollView.contentInset.top)
            phoneScrollView.setContentOffset(target, animated: !reduceMotion)
        case .toInfo:
            // Immediately cancel all intermediate pages and prioritize ONLY the last page + related artworks!
            isJumpingToDetails = true
            updateVisibleMediaPages(force: true, prioritizeLastPage: true)
            phoneScrollView.layoutIfNeeded()
            let infoRectInScroll = infoGlassCard.convert(infoGlassCard.bounds, to: phoneScrollView)
            let desiredTopClearance = view.safeAreaInsets.top + 64
            let minOffsetY = -phoneScrollView.contentInset.top
            let maxOffsetY = max(minOffsetY, phoneScrollView.contentSize.height - phoneScrollView.bounds.height + phoneScrollView.contentInset.bottom)
            let targetY = min(max(minOffsetY, infoRectInScroll.minY - desiredTopClearance), maxOffsetY)
            phoneScrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: !reduceMotion)
            DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.05 : 0.42)) { [weak self] in
                guard let self else { return }
                self.isJumpingToDetails = false
                self.updateVisibleMediaPages(force: true, prioritizeLastPage: true)
                self.checkRelatedFillAndPagination()
            }
        }
    }

    private func rebuildMoreMenu() {
        let saveAll = UIAction(title: "保存全部原图", image: UIImage(systemName: "square.and.arrow.down.on.square")) { [weak self] _ in
            guard let self else { return }
            self.channel.invokeMethod("saveAll", arguments: self.artworkID)
        }
        let copyLink = UIAction(title: "复制作品链接", image: UIImage(systemName: "link")) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = "https://www.pixiv.net/artworks/\(self.artworkID)"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        let copyInfo = UIAction(title: "复制作品信息", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = "\(self.detail.title) - \(self.detail.authorName) (https://www.pixiv.net/artworks/\(self.artworkID))"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        let shareAction = UIAction(title: "分享", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            guard let self else { return }
            self.presentShareSheet(from: self.moreButton)
        }

        let muteWork = UIAction(title: "屏蔽作品", image: UIImage(systemName: "eye.slash"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            self.channel.invokeMethod("muteWork", arguments: self.artworkID)
            self.onDismiss()
        }
        let muteAuthor = UIAction(title: "屏蔽画师", image: UIImage(systemName: "person.crop.circle.badge.xmark"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            self.channel.invokeMethod("muteAuthor", arguments: self.detail.authorId)
            self.onDismiss()
        }
        let report = UIAction(title: "举报", image: UIImage(systemName: "exclamationmark.triangle"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            self.presentReportSheet()
        }
        let dangerMenu = UIMenu(options: .displayInline, children: [muteWork, muteAuthor, report])
        moreButton.menu = UIMenu(title: "", children: [saveAll, copyInfo, shareAction, copyLink, dangerMenu])
    }

    private func buildFloatingBottomBar() {
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.cornerConfiguration = .capsule()
        view.addSubview(bottomBar)

        bottomStack.axis = .horizontal
        bottomStack.alignment = .center
        bottomStack.spacing = 6
        bottomStack.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.contentView.addSubview(bottomStack)

        configureBottomButton(bookmarkButton, symbol: "heart", label: "收藏", action: #selector(handleBookmarkTap))
        let longBookmark = UILongPressGestureRecognizer(target: self, action: #selector(handleBookmarkLongPress(_:)))
        bookmarkButton.addGestureRecognizer(longBookmark)

        configureBottomButton(saveButton, symbol: "arrow.down.circle", label: "保存原图", action: #selector(handleSaveTap))

        commentBarButton.translatesAutoresizingMaskIntoConstraints = false
        commentBarButton.accessibilityLabel = "评论"
        commentBarButton.addTarget(self, action: #selector(handleOpenComments), for: .touchUpInside)

        configureBottomButton(shareButton, symbol: "square.and.arrow.up", label: "分享", action: #selector(handleShareTap))

        [bookmarkButton, saveButton, commentBarButton, shareButton].forEach { bottomStack.addArrangedSubview($0) }

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bottomBar.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14),
            bottomBar.heightAnchor.constraint(equalToConstant: 52),

            bottomStack.leadingAnchor.constraint(equalTo: bottomBar.contentView.leadingAnchor, constant: 10),
            bottomStack.trailingAnchor.constraint(equalTo: bottomBar.contentView.trailingAnchor, constant: -10),
            bottomStack.topAnchor.constraint(equalTo: bottomBar.contentView.topAnchor, constant: 4),
            bottomStack.bottomAnchor.constraint(equalTo: bottomBar.contentView.bottomAnchor, constant: -4),
        ])
        updateBookmarkAppearance()
    }

    private func configureBottomButton(_ button: UIButton, symbol: String, label: String, action: Selector) {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        )
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        button.configuration = config
        button.applyLiquidGlassButtonStyle()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 48),
            button.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    // MARK: - Media Pages, Dynamic Per-Page Aspect Ratios, Progressive Tiers & Ugoira

    private func pagesSignature(for pages: [ArtworkDetailPayload.PageImage]) -> String {
        pages.map { "\($0.lowPreviewUrl ?? $0.lowPreviewPath ?? "")|\($0.previewUrl ?? $0.previewPath ?? "")" }
            .joined(separator: ";")
    }

    private func renderMediaPages() {
        let pages = detail.pages.isEmpty
            ? [ArtworkDetailPayload.PageImage(previewPath: nil, previewUrl: nil, originalPath: nil, originalUrl: nil, width: detail.width, height: detail.height)]
            : detail.pages

        let newSig = pagesSignature(for: pages) + (detail.isUgoira ? "|u\(detail.ugoiraFrames?.count ?? 0)" : "")
        if newSig == renderedPagesKey && pageImageViews.count == pages.count {
            return
        }
        renderedPagesKey = newSig

        stopUgoira()
        var preservedImages: [Int: UIImage] = [:]
        for (i, iv) in pageImageViews.enumerated() {
            if let img = iv.image {
                preservedImages[i] = img
            }
        }

        mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        mediaImageTokens.removeAll()
        pageLoadTokens.values.flatMap { $0 }.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        pageLoadTokens.removeAll()
        renderedPages = pages
        lastViewportWindowY = -.greatestFiniteMagnitude
        wasInDetailsZone = false
        pageImageViews.removeAll()
        pageContainers.removeAll()
        pageAspectConstraints.removeAll()
        pageLoadingBars.removeAll()
        pageLoadedTiers.removeAll()
        bottomEdgeReflectionView = nil
        bottomEdgeVisibleHeightConstraint = nil
        mediaStack.arrangedSubviews.forEach {
            mediaStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for (index, page) in pages.enumerated() {
            let isLastPage = index == pages.count - 1
            let container = UIView()
            container.backgroundColor = .tertiarySystemFill
            container.clipsToBounds = true
            container.layer.cornerRadius = 0
            container.isUserInteractionEnabled = true
            container.tag = index
            container.translatesAutoresizingMaskIntoConstraints = false

            // Only peek RAM cache for ratio estimation; NEVER trigger eager network loads for all pages!
            let targetCached = NativeArtworkImageLoader.shared.cachedImage(
                path: page.previewPath,
                url: page.previewUrl,
                blurred: false
            )
            let hasLowerTier = (page.lowPreviewPath?.isEmpty == false) || (page.lowPreviewUrl?.isEmpty == false)
            let lowerCached = hasLowerTier
                ? NativeArtworkImageLoader.shared.cachedImage(
                    path: page.lowPreviewPath,
                    url: page.lowPreviewUrl,
                    blurred: false
                )
                : nil
            let cardThumbCached: UIImage? = index == 0
                ? (preservedImages[0] ?? NativeArtworkImageLoader.shared.cachedImage(
                    path: initialCard.imagePath,
                    url: initialCard.imageUrl,
                    blurred: false
                ))
                : preservedImages[index]

            if let immediateImg = targetCached ?? lowerCached ?? cardThumbCached,
               immediateImg.size.width > 1, immediateImg.size.height > 1 {
                let realRatio = min(max(immediateImg.size.height / immediateImg.size.width, 0.22), 5.0)
                measuredPageRatios[index] = realRatio
            }
            let clampedRatio = resolvedRatioForPage(at: index, page: page)

            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFit
            imageView.clipsToBounds = true
            imageView.backgroundColor = .clear
            imageView.isUserInteractionEnabled = false
            imageView.tag = index
            imageView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(imageView)

            let loadingBar = NonLinearHorizontalProgressBar(style: .spotlight)
            loadingBar.translatesAutoresizingMaskIntoConstraints = false
            loadingBar.isHidden = true
            container.addSubview(loadingBar)

            let aspectConstraint = container.heightAnchor.constraint(equalTo: container.widthAnchor, multiplier: clampedRatio)
            NSLayoutConstraint.activate([
                imageView.topAnchor.constraint(equalTo: container.topAnchor),
                imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                aspectConstraint,

                loadingBar.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                loadingBar.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                loadingBar.widthAnchor.constraint(equalToConstant: 96),
                loadingBar.heightAnchor.constraint(equalToConstant: 3.5),
            ])

            pageContainers[index] = container
            pageAspectConstraints[index] = aspectConstraint
            pageLoadingBars[index] = loadingBar

            // Lightweight translucent capsule (avoids 30-50 live UIBlurEffect compositor passes during scroll!)
            if pages.count > 1 {
                let pill = UIView()
                pill.backgroundColor = UIColor.black.withAlphaComponent(0.56)
                pill.translatesAutoresizingMaskIntoConstraints = false
                pill.clipsToBounds = true
                pill.layer.cornerRadius = 11
                pill.layer.cornerCurve = .continuous
                pill.isUserInteractionEnabled = false
                let label = UILabel()
                label.text = "\(index + 1) / \(pages.count)"
                label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
                label.textColor = .white
                label.translatesAutoresizingMaskIntoConstraints = false
                pill.addSubview(label)
                container.addSubview(pill)
                NSLayoutConstraint.activate([
                    pill.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                    pill.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
                    label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
                    label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
                    label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 4),
                    label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -4),
                ])
            }

            if detail.isUgoira && index == 0 {
                let playBtn = UIButton(type: .system)
                var cfg = UIButton.Configuration.glass()
                cfg.cornerStyle = .capsule
                cfg.image = UIImage(systemName: ugoiraPlaying ? "pause.fill" : "play.fill")
                cfg.baseForegroundColor = .white
                playBtn.configuration = cfg
                playBtn.applyLiquidGlassButtonStyle()
                playBtn.translatesAutoresizingMaskIntoConstraints = false
                playBtn.addTarget(self, action: #selector(toggleUgoiraPlayback), for: .touchUpInside)
                container.addSubview(playBtn)
                NSLayoutConstraint.activate([
                    playBtn.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
                    playBtn.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
                    playBtn.widthAnchor.constraint(equalToConstant: 40),
                    playBtn.heightAnchor.constraint(equalToConstant: 40),
                ])
                ugoiraPlayBadge = playBtn
            }

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleImageTap(_:)))
            container.addGestureRecognizer(tap)
            pageImageViews.append(imageView)

            if isLastPage {
                let wrapper = UIView()
                wrapper.backgroundColor = .clear
                wrapper.clipsToBounds = false
                wrapper.translatesAutoresizingMaskIntoConstraints = false

                let reflectionView = UIImageView()
                reflectionView.contentMode = .scaleToFill
                reflectionView.clipsToBounds = false
                reflectionView.isUserInteractionEnabled = false
                reflectionView.isHidden = isTwoColumnActive
                reflectionView.translatesAutoresizingMaskIntoConstraints = false

                wrapper.addSubview(reflectionView)
                wrapper.addSubview(container)

                let visibleHeight = wrapper.bottomAnchor.constraint(
                    equalTo: container.bottomAnchor,
                    constant: isTwoColumnActive ? 0 : 42
                )
                NSLayoutConstraint.activate([
                    container.topAnchor.constraint(equalTo: wrapper.topAnchor),
                    container.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                    container.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),

                    reflectionView.topAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
                    reflectionView.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                    reflectionView.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
                    reflectionView.heightAnchor.constraint(equalToConstant: 44),

                    visibleHeight,
                ])
                bottomEdgeReflectionView = reflectionView
                bottomEdgeVisibleHeightConstraint = visibleHeight
                mediaStack.addArrangedSubview(wrapper)
            } else {
                mediaStack.addArrangedSubview(container)
            }

            // Seed page 0 immediately from RAM cache for 0ms zoom-in frame fidelity.
            if index == 0, let seed = targetCached ?? lowerCached ?? cardThumbCached {
                let seedTier = targetCached != nil ? 3 : (lowerCached != nil ? 2 : 1)
                applyLoadedImage(seed, at: 0, tier: seedTier, tag: "seed", animated: false)
            }
        }

        if detail.isUgoira, let frames = detail.ugoiraFrames, !frames.isEmpty {
            loadUgoiraFrames(frames)
        }
        padLoadStage = isTwoColumnActive ? .stage1PrimaryPages : .stage3FullViewport
        schedulePadStageFallbackIfNeeded()
        updatePadLeftVerticalAlignment()
        updateJumpButtonState(animated: false)
        updateVisibleMediaPages(force: true)
        advancePadLoadStageIfReady()
    }

    /// Schedules a bounded safety transition for iPad's 3-stage pipeline so slow network
    /// on page 1/2 or the first 6 related works never stalls subsequent stages indefinitely.
    private func schedulePadStageFallbackIfNeeded() {
        padStageFallbackWorkItem?.cancel()
        padStageFallbackWorkItem = nil
        guard isTwoColumnActive, padLoadStage != .stage3FullViewport else { return }

        let delay: TimeInterval = padLoadStage == .stage1PrimaryPages ? 0.45 : 0.55
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isTwoColumnActive else { return }
            if self.padLoadStage == .stage1PrimaryPages {
                self.transitionPadLoadStage(to: .stage2LeadRelated)
            } else if self.padLoadStage == .stage2LeadRelated {
                self.transitionPadLoadStage(to: .stage3FullViewport)
            }
        }
        padStageFallbackWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func advancePadLoadStageIfReady() {
        guard isTwoColumnActive else { return }
        switch padLoadStage {
        case .stage1PrimaryPages:
            let primaryCount = min(2, renderedPages.count)
            guard primaryCount > 0 else {
                transitionPadLoadStage(to: .stage2LeadRelated)
                return
            }
            let ready = (0..<primaryCount).allSatisfy { idx in
                (pageLoadedTiers[idx] ?? 0) >= 2
            }
            if ready {
                transitionPadLoadStage(to: .stage2LeadRelated)
            }
        case .stage2LeadRelated:
            if relatedState == .empty {
                transitionPadLoadStage(to: .stage3FullViewport)
            } else if relatedState == .loaded && relatedMasonryView.areLeadCardsSettled(limit: 6) {
                transitionPadLoadStage(to: .stage3FullViewport)
            }
        case .stage3FullViewport:
            break
        }
    }

    private func transitionPadLoadStage(to next: PadLoadStage) {
        guard next.rawValue > padLoadStage.rawValue else { return }
        padLoadStage = next
        schedulePadStageFallbackIfNeeded()
        updateVisibleRelatedCards(force: true)
        if next == .stage3FullViewport {
            updateVisibleMediaPages(force: true)
        } else {
            advancePadLoadStageIfReady()
        }
    }

    /// Viewport-windowed multi-page loader & offscreen memory evictor:
    /// - On iPad Stage 1 & Stage 2: strictly prioritizes ONLY pages `0..<min(2, count)`
    ///   until the first 2 pages and lead 6 related cards settle (or the user actively
    ///   scrolls past page 1, which immediately promotes to Stage 3).
    /// - On iPad Stage 3: strictly loads ONLY `[firstVis ... lastVis + 1]` (plus `firstVis - 1`)
    ///   and evicts bitmaps > 2 pages away so multi-page NSFW browsing stays locked at 120fps.
    /// - On iPhone: loads `[firstVis - 1 ... lastVis + 2]`, cancels intermediate pages on
    ///   jump-to-info, and skips redundant rescans once inside the details/related zone.
    private func updateVisibleMediaPages(force: Bool = false, prioritizeLastPage: Bool = false) {
        let count = renderedPages.count
        guard count > 0, pageImageViews.count == count else { return }

        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let offsetY = activeScroll.contentOffset.y

        // Once scrolled completely past all artwork pages into the caption/related zone on
        // single-column layout, keep the last 2 pages resident and skip redundant per-80pt
        // scans/evictions so scrolling inside the details & related area stays locked at 120fps.
        let mediaHeight = mediaStack.bounds.height
        let inDetailsZone = !isTwoColumnActive && !isJumpingToDetails && mediaHeight > 20 && offsetY > mediaHeight + 120
        if inDetailsZone && wasInDetailsZone && !force {
            return
        }
        if !force && abs(offsetY - lastViewportWindowY) < 80 {
            return
        }
        lastViewportWindowY = offsetY
        wasInDetailsZone = inDetailsZone

        let viewportH = max(activeScroll.bounds.height, view.bounds.height, 600)
        let visMinY = offsetY
        let visMaxY = offsetY + viewportH

        var desiredLoad = Set<Int>()
        var keepResident = Set<Int>()
        var visibleNow = Set<Int>()

        if isJumpingToDetails {
            // Cancel every intermediate page; keep ONLY last page!
            let lastIdx = count - 1
            desiredLoad.insert(lastIdx)
            keepResident.insert(lastIdx)
            visibleNow.insert(lastIdx)
        } else {
            var firstVis: Int?
            var lastVis: Int?

            for idx in 0..<count {
                guard let container = pageContainers[idx] else { continue }
                let hostView = (idx == count - 1) ? (container.superview ?? container) : container
                let frame = hostView.frame
                // Before first layout pass, frames are zero -> default to page 0..1.
                if frame.height <= 1 {
                    if idx <= 1 {
                        firstVis = firstVis ?? 0
                        lastVis = max(lastVis ?? 0, idx)
                    }
                    continue
                }
                if frame.maxY >= visMinY && frame.minY <= visMaxY {
                    firstVis = firstVis ?? idx
                    lastVis = idx
                    visibleNow.insert(idx)
                }
            }

            // If the user actively scrolls past page 1 on iPad, promote to Stage 3 immediately
            // so scrolling is never starved waiting for related cards.
            if isTwoColumnActive && padLoadStage != .stage3FullViewport, let lv = lastVis, lv >= 2 {
                padLoadStage = .stage3FullViewport
                padStageFallbackWorkItem?.cancel()
                padStageFallbackWorkItem = nil
                updateVisibleRelatedCards(force: true)
            }

            if isTwoColumnActive && padLoadStage != .stage3FullViewport {
                // Stage 1 / Stage 2 on iPad: strictly first 2 artwork pages only!
                let cap = min(count - 1, 1)
                for i in 0...cap {
                    desiredLoad.insert(i)
                    keepResident.insert(i)
                    visibleNow.insert(i)
                }
            } else if let fv = firstVis, let lv = lastVis {
                let loadLow = max(0, fv - 1)
                let loadHigh = min(count - 1, lv + (isTwoColumnActive ? 1 : 2))
                for i in loadLow...loadHigh { desiredLoad.insert(i) }

                let evictRadius = isTwoColumnActive ? 2 : 3
                let residentLow = max(0, fv - evictRadius)
                let residentHigh = min(count - 1, lv + evictRadius)
                for i in residentLow...residentHigh { keepResident.insert(i) }
            } else {
                // Scrolled into details/related section below all media pages -> keep last page only!
                let lastIdx = count - 1
                desiredLoad.insert(lastIdx)
                keepResident.insert(lastIdx)
                if lastIdx > 0 { keepResident.insert(lastIdx - 1) }
            }

            if prioritizeLastPage {
                desiredLoad.insert(count - 1)
                keepResident.insert(count - 1)
            }
        }

        // 1) Cancel in-flight loads outside `desiredLoad`, and evict bitmaps outside `keepResident`.
        for idx in 0..<count {
            if !desiredLoad.contains(idx) {
                cancelPageLoads(at: idx)
                pageLoadingBars[idx]?.stopAnimating(animated: false)
                pageLoadingBars[idx]?.isHidden = true
            }
            if !keepResident.contains(idx) {
                let iv = pageImageViews[idx]
                if iv.image != nil {
                    iv.image = nil
                    iv.alpha = 0
                    pageContainers[idx]?.backgroundColor = .tertiarySystemFill
                    pageLoadedTiers[idx] = 0
                }
            }
        }

        // 2) Ensure pages in `desiredLoad` are populated (from RAM cache or network).
        // Load currently visible pages first, then lookahead neighbors.
        let orderedTargets = desiredLoad.sorted { lhs, rhs in
            let lVis = visibleNow.contains(lhs)
            let rVis = visibleNow.contains(rhs)
            if lVis != rVis { return lVis }
            if prioritizeLastPage {
                if lhs == count - 1 { return true }
                if rhs == count - 1 { return false }
            }
            return lhs < rhs
        }

        for idx in orderedTargets {
            ensurePageLoaded(at: idx, highPriority: visibleNow.contains(idx) || (prioritizeLastPage && idx == count - 1))
        }
    }

    private func cancelPageLoads(at index: Int) {
        if let tokens = pageLoadTokens.removeValue(forKey: index) {
            tokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        }
    }

    private func ensurePageLoaded(at index: Int, highPriority: Bool) {
        guard renderedPages.indices.contains(index),
              pageImageViews.indices.contains(index) else { return }

        let imageView = pageImageViews[index]
        let currentTier = pageLoadedTiers[index] ?? 0
        if currentTier >= 3 && imageView.image != nil {
            return
        }
        // Already fetching this page
        if !(pageLoadTokens[index]?.isEmpty ?? true) && imageView.image != nil {
            return
        }

        let page = renderedPages[index]
        let loadingBar = pageLoadingBars[index]

        let targetCached = NativeArtworkImageLoader.shared.cachedImage(
            path: page.previewPath,
            url: page.previewUrl,
            blurred: false
        )
        if let targetCached {
            cancelPageLoads(at: index)
            applyLoadedImage(targetCached, at: index, tier: 3, tag: "target", animated: false)
            return
        }

        let hasLowerTier = (page.lowPreviewPath?.isEmpty == false) || (page.lowPreviewUrl?.isEmpty == false)
        let lowerCached = hasLowerTier
            ? NativeArtworkImageLoader.shared.cachedImage(path: page.lowPreviewPath, url: page.lowPreviewUrl, blurred: false)
            : nil

        if let lowerCached, currentTier < 2 {
            applyLoadedImage(lowerCached, at: index, tier: 2, tag: "low", animated: false)
        } else if index == 0, currentTier < 1,
                  let thumb = NativeArtworkImageLoader.shared.cachedImage(path: initialCard.imagePath, url: initialCard.imageUrl, blurred: false) {
            applyLoadedImage(thumb, at: index, tier: 1, tag: "thumb", animated: false)
        } else if imageView.image == nil {
            loadingBar?.isHidden = false
            loadingBar?.startAnimating()
        }

        guard pageLoadTokens[index]?.isEmpty ?? true else { return }
        var tokens: [UUID] = []

        let targetEqualsLower = (page.lowPreviewPath == page.previewPath && page.lowPreviewUrl == page.previewUrl)
        if hasLowerTier && !targetEqualsLower && (pageLoadedTiers[index] ?? 0) < 2 {
            if let lowToken = NativeArtworkImageLoader.shared.loadImage(
                path: page.lowPreviewPath,
                url: page.lowPreviewUrl,
                blurred: false,
                priority: highPriority,
                completion: { [weak self] image in
                    guard let self, let image else { return }
                    self.applyLoadedImage(image, at: index, tier: 2, tag: "low", animated: true)
                }
            ) {
                tokens.append(lowToken)
            }
        }

        if let targetToken = NativeArtworkImageLoader.shared.loadImage(
            path: page.previewPath,
            url: page.previewUrl,
            blurred: false,
            priority: highPriority,
            completion: { [weak self] image in
                guard let self else { return }
                self.pageLoadTokens.removeValue(forKey: index)
                guard let image else { return }
                self.applyLoadedImage(image, at: index, tier: 3, tag: "target", animated: true)
            }
        ) {
            tokens.append(targetToken)
        }

        if !tokens.isEmpty {
            pageLoadTokens[index] = tokens
        }
    }

    private func applyLoadedImage(_ img: UIImage, at index: Int, tier: Int, tag: String, animated: Bool) {
        guard pageImageViews.indices.contains(index) else { return }
        let currentTier = pageLoadedTiers[index] ?? 0
        guard tier >= currentTier else { return }
        pageLoadedTiers[index] = tier

        let imageView = pageImageViews[index]
        let container = pageContainers[index]
        let loadingBar = pageLoadingBars[index]

        loadingBar?.stopAnimating(animated: animated)
        loadingBar?.isHidden = true
        container?.backgroundColor = .clear
        imageView.setArtworkImage(img, animated: animated, duration: 0.20)
        updatePageAspectRatioIfNeeded(at: index, for: img)

        if index == renderedPages.count - 1, !isTwoColumnActive, let edgeView = bottomEdgeReflectionView {
            NativeArtworkImageLoader.shared.loadBottomEdgeReflection(
                from: img,
                cacheIdentifier: "prog4-\(artworkID)-\(index)-\(tag)"
            ) { [weak edgeView] reflected in
                guard let edgeView, let reflected else { return }
                edgeView.setArtworkImage(reflected, animated: animated, duration: 0.20)
            }
        }
        if index == 0 {
            extractPaletteIfNeeded(from: img)
            updatePadAmbientGlow(from: img, animated: animated)
        }
        if isTwoColumnActive && index < 2 && padLoadStage == .stage1PrimaryPages {
            advancePadLoadStageIfReady()
        }
    }

    /// Dynamically adapts each page's height constraint to its actual loaded image aspect
    /// ratio WITHOUT causing vertical scroll jumps when pages above/at the top edge settle.
    private func updatePageAspectRatioIfNeeded(at index: Int, for image: UIImage) {
        guard image.size.width > 1, image.size.height > 1,
              let container = pageContainers[index] else { return }

        let actualRatio = min(max(image.size.height / image.size.width, 0.22), 5.0)
        let hadMeasuredRatio = measuredPageRatios[index] != nil
        let previousRatio = measuredPageRatios[index] ?? pageAspectConstraints[index]?.multiplier ?? actualRatio
        let threshold: CGFloat = hadMeasuredRatio ? 0.025 : 0.01
        guard abs(actualRatio - previousRatio) > threshold || pageAspectConstraints[index] == nil else {
            return
        }

        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let oldHeight = container.bounds.height
        let hostView = (index == renderedPages.count - 1) ? (container.superview ?? container) : container
        let hostMinY = hostView.frame.minY
        let shouldCompensateOffset = oldHeight > 1 && hostMinY < activeScroll.contentOffset.y + 4

        measuredPageRatios[index] = actualRatio
        UIView.performWithoutAnimation {
            if let oldConstraint = pageAspectConstraints[index] {
                oldConstraint.isActive = false
            }
            let nextConstraint = container.heightAnchor.constraint(equalTo: container.widthAnchor, multiplier: actualRatio)
            nextConstraint.isActive = true
            pageAspectConstraints[index] = nextConstraint

            if shouldCompensateOffset && container.bounds.width > 1 {
                let newHeight = container.bounds.width * actualRatio
                let delta = newHeight - oldHeight
                if abs(delta) > 0.5 {
                    activeScroll.layoutIfNeeded()
                    activeScroll.contentOffset.y += delta
                }
            }
        }

        if index == 0 {
            applyLandscapeTopSafeInsetIfNeeded()
        }
        if isTwoColumnActive {
            updatePadLeftVerticalAlignment()
        }
        updateJumpButtonState(animated: false)
    }

    // MARK: - Dynamic Theme Palette (Extracted from First Page)

    private func extractPaletteIfNeeded(from image: UIImage) {
        guard !didExtractPalette else { return }
        didExtractPalette = true
        NativeArtworkImageLoader.shared.extractArtworkPalette(
            from: image,
            cacheIdentifier: "\(artworkID)"
        ) { [weak self] palette in
            guard let self else { return }
            guard palette != self.currentPalette else { return }
            self.currentPalette = palette
            self.applyDynamicPalette(animated: true)
        }
    }

    private func applyDynamicPalette(animated: Bool) {
        let palette = currentPalette
        let applyBlock = {
            self.infoCardTintView.backgroundColor = palette.infoCardTintOverlay
            self.authorCard.backgroundColor = palette.authorCardBackground
            self.authorCard.layer.borderColor = palette.authorCardBorder.resolvedColor(with: self.traitCollection).cgColor
            self.tagsContainer.applyPalette(palette, traitCollection: self.traitCollection)
            self.updateFollowAppearance()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled && view.window != nil {
            UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                applyBlock()
            }
        } else {
            applyBlock()
        }
    }

    private func loadUgoiraFrames(_ frames: [ArtworkDetailPayload.UgoiraFrame]) {
        var loaded = Array<UIImage?>(repeating: nil, count: frames.count)
        let group = DispatchGroup()
        for (i, frame) in frames.enumerated() {
            group.enter()
            if let token = NativeArtworkImageLoader.shared.loadImage(
                path: frame.path,
                url: frame.url,
                priority: true,
                completion: { image in
                    loaded[i] = image
                    group.leave()
                }
            ) {
                mediaImageTokens.append(token)
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            let images = loaded.compactMap { $0 }
            guard images.count >= 2 else { return }
            self.ugoiraImages = images
            self.ugoiraDelays = frames.prefix(images.count).map { max(0.03, TimeInterval($0.delayMs) / 1000.0) }
            self.ugoiraIndex = 0
            if self.ugoiraPlaying {
                self.scheduleNextUgoiraFrame()
            }
        }
    }

    private func scheduleNextUgoiraFrame() {
        ugoiraTimer?.invalidate()
        guard ugoiraPlaying, !ugoiraImages.isEmpty, let firstImageView = pageImageViews.first else { return }
        firstImageView.image = ugoiraImages[ugoiraIndex]
        let delay = ugoiraDelays.indices.contains(ugoiraIndex) ? ugoiraDelays[ugoiraIndex] : 0.1
        ugoiraIndex = (ugoiraIndex + 1) % ugoiraImages.count
        ugoiraTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.scheduleNextUgoiraFrame()
        }
    }

    private func stopUgoira() {
        ugoiraTimer?.invalidate()
        ugoiraTimer = nil
    }

    @objc private func toggleUgoiraPlayback() {
        ugoiraPlaying.toggle()
        var cfg = ugoiraPlayBadge?.configuration
        cfg?.image = UIImage(systemName: ugoiraPlaying ? "pause.fill" : "play.fill")
        ugoiraPlayBadge?.configuration = cfg
        if ugoiraPlaying {
            scheduleNextUgoiraFrame()
        } else {
            stopUgoira()
        }
    }

    // MARK: - Details Section (Liquid Glass Info Card + Related Skeleton/Empty/Waterfall)

    private func buildDetailsSection() {
        infoGlassCard.cornerConfiguration = .corners(radius: 24)
        infoGlassCard.contentView.clipsToBounds = true
        infoGlassCard.contentView.layer.cornerRadius = 24
        infoGlassCard.contentView.layer.cornerCurve = .continuous
        infoGlassCard.layer.shadowColor = UIColor.black.cgColor
        infoGlassCard.layer.shadowOpacity = 0.08
        infoGlassCard.layer.shadowRadius = 18
        infoGlassCard.layer.shadowOffset = CGSize(width: 0, height: 6)
        infoGlassCard.translatesAutoresizingMaskIntoConstraints = false

        infoCardTintView.isUserInteractionEnabled = false
        infoCardTintView.layer.cornerRadius = 24
        infoCardTintView.layer.cornerCurve = .continuous
        infoCardTintView.clipsToBounds = true
        infoCardTintView.translatesAutoresizingMaskIntoConstraints = false
        infoGlassCard.contentView.addSubview(infoCardTintView)

        infoContentStack.axis = .vertical
        infoContentStack.alignment = .fill
        infoContentStack.spacing = 12
        infoContentStack.isLayoutMarginsRelativeArrangement = true
        infoContentStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
        infoContentStack.translatesAutoresizingMaskIntoConstraints = false
        infoGlassCard.contentView.addSubview(infoContentStack)
        NSLayoutConstraint.activate([
            infoCardTintView.topAnchor.constraint(equalTo: infoGlassCard.contentView.topAnchor),
            infoCardTintView.leadingAnchor.constraint(equalTo: infoGlassCard.contentView.leadingAnchor),
            infoCardTintView.trailingAnchor.constraint(equalTo: infoGlassCard.contentView.trailingAnchor),
            infoCardTintView.bottomAnchor.constraint(equalTo: infoGlassCard.contentView.bottomAnchor),

            infoContentStack.topAnchor.constraint(equalTo: infoGlassCard.contentView.topAnchor),
            infoContentStack.leadingAnchor.constraint(equalTo: infoGlassCard.contentView.leadingAnchor),
            infoContentStack.trailingAnchor.constraint(equalTo: infoGlassCard.contentView.trailingAnchor),
            infoContentStack.bottomAnchor.constraint(equalTo: infoGlassCard.contentView.bottomAnchor),
        ])

        authorCard.backgroundColor = currentPalette.authorCardBackground
        authorCard.layer.cornerRadius = 16
        authorCard.layer.cornerCurve = .continuous
        authorCard.layer.borderWidth = 0.5
        authorCard.layer.borderColor = currentPalette.authorCardBorder.resolvedColor(with: traitCollection).cgColor
        let authorTap = UITapGestureRecognizer(target: self, action: #selector(handleOpenAuthor))
        authorCard.addGestureRecognizer(authorTap)

        authorAvatar.translatesAutoresizingMaskIntoConstraints = false
        authorAvatar.contentMode = .scaleAspectFill
        authorAvatar.backgroundColor = .tertiarySystemFill
        authorAvatar.tintColor = .tertiaryLabel
        authorAvatar.image = UIImage(systemName: "person.crop.circle.fill")
        authorAvatar.layer.cornerRadius = 21
        authorAvatar.clipsToBounds = true

        authorNameLabel.translatesAutoresizingMaskIntoConstraints = false
        authorNameLabel.font = .preferredFont(forTextStyle: .headline)
        authorNameLabel.textColor = .label
        authorNameLabel.numberOfLines = 1

        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.setContentHuggingPriority(.required, for: .horizontal)
        followButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        followButton.addTarget(self, action: #selector(handleToggleFollow), for: .touchUpInside)

        authorCard.addSubview(authorAvatar)
        authorCard.addSubview(authorNameLabel)
        authorCard.addSubview(followButton)
        NSLayoutConstraint.activate([
            authorCard.heightAnchor.constraint(equalToConstant: 60),
            authorAvatar.leadingAnchor.constraint(equalTo: authorCard.leadingAnchor, constant: 12),
            authorAvatar.centerYAnchor.constraint(equalTo: authorCard.centerYAnchor),
            authorAvatar.widthAnchor.constraint(equalToConstant: 42),
            authorAvatar.heightAnchor.constraint(equalToConstant: 42),

            authorNameLabel.leadingAnchor.constraint(equalTo: authorAvatar.trailingAnchor, constant: 12),
            authorNameLabel.centerYAnchor.constraint(equalTo: authorCard.centerYAnchor),
            authorNameLabel.trailingAnchor.constraint(lessThanOrEqualTo: followButton.leadingAnchor, constant: -10),

            followButton.trailingAnchor.constraint(equalTo: authorCard.trailingAnchor, constant: -12),
            followButton.centerYAnchor.constraint(equalTo: authorCard.centerYAnchor),
        ])

        titleLabel.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        titleLabel.setContentHuggingPriority(.required, for: .vertical)

        originalTitleLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 13, weight: .regular))
        originalTitleLabel.textColor = .secondaryLabel
        originalTitleLabel.numberOfLines = 0
        originalTitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        originalTitleLabel.setContentHuggingPriority(.required, for: .vertical)
        originalTitleLabel.isHidden = true

        titleTextStack.axis = .vertical
        titleTextStack.alignment = .fill
        titleTextStack.spacing = 4
        titleTextStack.setContentCompressionResistancePriority(.required, for: .vertical)
        titleTextStack.addArrangedSubview(titleLabel)
        titleTextStack.addArrangedSubview(originalTitleLabel)

        translationToggleButton.isHidden = true
        translationToggleButton.setContentHuggingPriority(.required, for: .horizontal)
        translationToggleButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        translationToggleButton.addTarget(self, action: #selector(handleToggleTranslation), for: .touchUpInside)

        titleHeaderRow.axis = .horizontal
        titleHeaderRow.alignment = .top
        titleHeaderRow.spacing = 6
        titleHeaderRow.addArrangedSubview(titleTextStack)
        titleHeaderRow.addArrangedSubview(translationToggleButton)

        metaLabel.font = .preferredFont(forTextStyle: .caption1)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 0

        captionLabel.font = .preferredFont(forTextStyle: .body)
        captionLabel.textColor = .label
        captionLabel.numberOfLines = 0

        tagsContainer.onSelectTag = { [weak self] tag in
            guard let self else { return }
            let channel = self.channel
            self.presentingViewController?.dismiss(animated: true) {
                channel.invokeMethod("openTag", arguments: tag)
            }
        }

        [authorCard, titleHeaderRow, metaLabel, captionLabel, tagsContainer]
            .forEach { infoContentStack.addArrangedSubview($0) }

        if translationStateObserver == nil {
            translationStateObserver = NotificationCenter.default.addObserver(
                forName: .pixapTranslationStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleTranslationStateChanged()
            }
        }

        relatedHeaderLabel.text = "相关作品"
        relatedHeaderLabel.font = UIFontMetrics(forTextStyle: .title3).scaledFont(for: .systemFont(ofSize: 18, weight: .bold))
        relatedHeaderLabel.textColor = .label
        relatedHeaderLabel.isHidden = false

        relatedSlotContainer.backgroundColor = .clear
        relatedSlotContainer.clipsToBounds = false
        relatedSlotContainer.translatesAutoresizingMaskIntoConstraints = false

        relatedMasonryView.onSelectItem = { [weak self] allItems, idx in
            guard let self else { return }
            self.onOpenRelated(allItems, idx) { [weak self] targetId in
                self?.relatedMasonryView.sourceImageView(for: targetId)
            }
        }
        relatedMasonryView.onLeadBatchSettled = { [weak self] in
            self?.advancePadLoadStageIfReady()
        }

        [infoGlassCard, relatedHeaderLabel, relatedSlotContainer]
            .forEach { detailsStack.addArrangedSubview($0) }
        attachRelatedSlotView(relatedSkeletonView)
    }

    private func attachRelatedSlotView(_ target: UIView) {
        guard activeRelatedSlotView !== target else { return }
        if let old = activeRelatedSlotView {
            old.removeFromSuperview()
        }
        activeRelatedSlotView = target
        target.isHidden = false
        target.translatesAutoresizingMaskIntoConstraints = false
        relatedSlotContainer.addSubview(target)
        NSLayoutConstraint.activate([
            target.topAnchor.constraint(equalTo: relatedSlotContainer.topAnchor),
            target.leadingAnchor.constraint(equalTo: relatedSlotContainer.leadingAnchor),
            target.trailingAnchor.constraint(equalTo: relatedSlotContainer.trailingAnchor),
            target.bottomAnchor.constraint(equalTo: relatedSlotContainer.bottomAnchor),
        ])
    }

    private func renderDetails() {
        authorNameLabel.text = detail.authorName
        applyCurrentTitlePresentation(animated: false)
        titleHeaderRow.isHidden = detail.title.isEmpty && stripHTML(detail.caption).isEmpty

        var parts: [String] = ["ID \(detail.id)", "\(detail.width) × \(detail.height)"]
        if detail.totalView > 0 { parts.append("浏览 \(detail.totalView)") }
        if detail.totalBookmarks > 0 { parts.append("收藏 \(detail.totalBookmarks)") }
        if !detail.createDate.isEmpty { parts.append(detail.createDate) }
        metaLabel.text = parts.joined(separator: "  ·  ")

        let cleanCaption = stripHTML(detail.caption)
        applyCurrentCaptionPresentation(originalCaption: cleanCaption, animated: false)
        captionLabel.isHidden = cleanCaption.isEmpty

        let useTranslatedTags = TranslationService.shared.isFeatureAvailable && !showingOriginalTranslation
        tagsContainer.configure(
            tags: detail.tags,
            aiTranslations: aiTranslatedTags,
            preferTranslatedOnly: useTranslatedTags,
            palette: currentPalette,
            traitCollection: traitCollection
        )
        tagsContainer.isHidden = detail.tags.isEmpty

        updateTranslationToggleVisibility()
        triggerDetailTranslationsIfNeeded()

        updateFollowAppearance()
        updateBookmarkAppearance()
        if let total = detail.totalComments {
            commentBarButton.setCount(total)
        }

        NativeArtworkImageLoader.shared.cancel(avatarImageToken)
        avatarImageToken = nil
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(
            path: detail.authorAvatarPath,
            url: detail.authorAvatarUrl
        ) {
            authorAvatar.setArtworkImage(cachedAvatar, animated: false)
        } else if let token = NativeArtworkImageLoader.shared.loadImage(
            path: detail.authorAvatarPath,
            url: detail.authorAvatarUrl,
            completion: { [weak self] image in
                guard let self, let image else { return }
                self.authorAvatar.setArtworkImage(image, animated: true)
            }
        ) {
            avatarImageToken = token
        }

        renderRelatedArtworks()
    }

    private func renderRelatedArtworks() {
        let cols = isTwoColumnActive ? 3 : 2
        relatedSkeletonView.columns = cols

        if let related = detail.related, !related.isEmpty {
            relatedState = .loaded
            relatedHeaderLabel.isHidden = false
            relatedSkeletonView.stopShimmer()
            relatedSkeletonView.setCollapsed(true)
            relatedEmptyView.setCollapsed(true)
            relatedMasonryView.setCollapsed(false)
            attachRelatedSlotView(relatedMasonryView)
            relatedMasonryView.configure(
                items: related,
                columns: cols,
                nsfwMode: detail.nsfwMode
            )
            updateVisibleRelatedCards(force: true)
            advancePadLoadStageIfReady()
            return
        }

        switch relatedState {
        case .loading:
            relatedHeaderLabel.isHidden = false
            relatedEmptyView.setCollapsed(true)
            relatedMasonryView.setCollapsed(true)
            relatedSkeletonView.setCollapsed(false)
            attachRelatedSlotView(relatedSkeletonView)
            relatedSkeletonView.startShimmer()
        case .empty:
            relatedHeaderLabel.isHidden = false
            relatedSkeletonView.stopShimmer()
            relatedSkeletonView.setCollapsed(true)
            relatedMasonryView.setCollapsed(true)
            relatedEmptyView.setCollapsed(false)
            attachRelatedSlotView(relatedEmptyView)
            relatedMasonryView.configure(items: [], columns: cols, nsfwMode: detail.nsfwMode)
            advancePadLoadStageIfReady()
        case .loaded:
            relatedHeaderLabel.isHidden = false
            relatedSkeletonView.stopShimmer()
            relatedSkeletonView.setCollapsed(true)
            relatedMasonryView.setCollapsed(true)
            relatedEmptyView.setCollapsed(false)
            attachRelatedSlotView(relatedEmptyView)
        }
    }

    private func updateVisibleRelatedCards(force: Bool) {
        guard relatedState == .loaded,
              activeRelatedSlotView === relatedMasonryView,
              !relatedMasonryView.isHidden else { return }

        let activeScroll = isTwoColumnActive ? padRightScroll : phoneScrollView
        let y = activeScroll.contentOffset.y
        if !force && abs(y - lastRelatedViewportY) < 70 {
            return
        }
        lastRelatedViewportY = y

        // If the user actively scrolls the related column on iPad during Stage 2,
        // promote immediately to Stage 3 so scrolling never stalls.
        if isTwoColumnActive && padLoadStage == .stage2LeadRelated && y > -activeScroll.contentInset.top + 80 {
            padLoadStage = .stage3FullViewport
            padStageFallbackWorkItem?.cancel()
            padStageFallbackWorkItem = nil
        }

        let mode: RelatedMasonryGridView.LoadMode
        if !isTwoColumnActive {
            mode = .viewport
        } else {
            switch padLoadStage {
            case .stage1PrimaryPages:
                mode = .cacheOnly
            case .stage2LeadRelated:
                mode = .leadBatch(limit: 6)
            case .stage3FullViewport:
                mode = .viewport
            }
        }
        relatedMasonryView.updateVisibleCards(in: activeScroll, mode: mode)
    }

    private func checkRelatedFillAndPagination() {
        guard !isLoadingMoreRelated,
              let next = relatedNextUrl, !next.isEmpty else { return }

        let activeScroll = isTwoColumnActive ? padRightScroll : phoneScrollView
        guard activeScroll.bounds.height > 100 else { return }

        let contentH = activeScroll.contentSize.height
        let visibleBottom = activeScroll.contentOffset.y + activeScroll.bounds.height
        let needsFillFirstScreen = contentH > 0 && contentH < activeScroll.bounds.height + 80
        let nearBottom = contentH > 0 && (contentH - visibleBottom) < 420

        if needsFillFirstScreen || nearBottom {
            loadMoreRelated()
        }
    }

    private func loadMoreRelated() {
        guard !isLoadingMoreRelated, let next = relatedNextUrl, !next.isEmpty else { return }
        isLoadingMoreRelated = true
        channel.invokeMethod("fetchRelated", arguments: ["id": artworkID, "nextUrl": next]) { [weak self] raw in
            guard let self else { return }
            self.isLoadingMoreRelated = false
            guard let payload = Self.decodeRelatedResponse(from: raw) else {
                self.relatedNextUrl = nil
                return
            }
            self.relatedNextUrl = payload.nextUrl
            let incoming = payload.items ?? []
            guard !incoming.isEmpty else { return }
            var current = self.detail.related ?? []
            let existingIDs = Set(current.map(\.id))
            let deduped = incoming.filter { !existingIDs.contains($0.id) }
            guard !deduped.isEmpty else { return }
            current.append(contentsOf: deduped)
            self.detail.related = current
            self.relatedMasonryView.append(items: deduped)
            self.updateVisibleRelatedCards(force: true)
            DispatchQueue.main.async { [weak self] in
                self?.checkRelatedFillAndPagination()
            }
        }
    }

    private static func decodeRelatedResponse(from raw: Any?) -> RelatedResponsePayload? {
        if let dict = raw as? [String: Any],
           JSONSerialization.isValidJSONObject(dict),
           let data = try? JSONSerialization.data(withJSONObject: dict),
           let decoded = try? JSONDecoder().decode(RelatedResponsePayload.self, from: data) {
            return decoded
        }
        if let list = raw as? [[String: Any]],
           JSONSerialization.isValidJSONObject(list),
           let data = try? JSONSerialization.data(withJSONObject: list),
           let items = try? JSONDecoder().decode([ArtworkCardItem].self, from: data) {
            return RelatedResponsePayload(nextUrl: nil, items: items)
        }
        return nil
    }

    private func updateFollowAppearance() {
        var cfg: UIButton.Configuration
        if detail.isFollowed {
            cfg = UIButton.Configuration.plain()
            cfg.background.backgroundColor = currentPalette.tagBackground
            cfg.background.strokeColor = currentPalette.tagBorder
            cfg.background.strokeWidth = 0.5
            cfg.baseForegroundColor = currentPalette.tagForeground
            cfg.title = "已关注"
        } else {
            cfg = UIButton.Configuration.filled()
            cfg.baseBackgroundColor = currentPalette.followAccentBackground
            cfg.baseForegroundColor = currentPalette.followAccentForeground
            cfg.title = "关注"
        }
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 15, bottom: 6, trailing: 15)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        followButton.configuration = cfg
    }

    private func updateBookmarkAppearance() {
        var cfg = bookmarkButton.configuration
        cfg?.image = UIImage(
            systemName: detail.isBookmarked ? "heart.fill" : "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        )
        cfg?.baseForegroundColor = detail.isBookmarked ? .systemPink : .label
        bookmarkButton.configuration = cfg
    }

    // MARK: - Instant Non-Blocking Fetch via Flutter Bridge

    private func fetchFullDetail() {
        guard !didFetchDetail else { return }
        didFetchDetail = true

        channel.invokeMethod("fetchDetail", arguments: artworkID) { [weak self] raw in
            guard let self,
                  let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  var decoded = try? JSONDecoder().decode(ArtworkDetailPayload.self, from: data) else {
                return
            }
            if decoded.related == nil {
                decoded.related = self.detail.related
            }
            if decoded.totalComments == nil {
                decoded.totalComments = self.detail.totalComments
            }
            let pagesChanged = decoded.pages != self.detail.pages || decoded.ugoiraFrames != self.detail.ugoiraFrames
            self.detail = decoded
            self.applyLandscapeTopSafeInsetIfNeeded()
            if pagesChanged {
                self.renderMediaPages()
            }
            self.renderDetails()
        }

        relatedState = .loading
        renderRelatedArtworks()

        channel.invokeMethod("fetchRelated", arguments: ["id": artworkID]) { [weak self] raw in
            guard let self else { return }
            if let payload = Self.decodeRelatedResponse(from: raw),
               let items = payload.items, !items.isEmpty {
                self.relatedNextUrl = payload.nextUrl
                self.detail.related = items
                self.relatedState = .loaded
                self.renderRelatedArtworks()
                DispatchQueue.main.async { [weak self] in
                    self?.checkRelatedFillAndPagination()
                }
                return
            }

            // Retry once after 0.6s in case of transient connection contention; if still empty,
            // confirm empty state and display the subtle `———— 暂无 ————` indicator.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, (self.detail.related ?? []).isEmpty else { return }
                self.channel.invokeMethod("fetchRelated", arguments: ["id": self.artworkID, "force": true]) { [weak self] retryRaw in
                    guard let self else { return }
                    let retryPayload = Self.decodeRelatedResponse(from: retryRaw)
                    let items = retryPayload?.items ?? []
                    self.relatedNextUrl = retryPayload?.nextUrl
                    self.detail.related = items
                    self.relatedState = items.isEmpty ? .empty : .loaded
                    self.renderRelatedArtworks()
                    if !items.isEmpty {
                        DispatchQueue.main.async { [weak self] in
                            self?.checkRelatedFillAndPagination()
                        }
                    }
                }
            }
        }

        channel.invokeMethod("fetchCommentCount", arguments: artworkID) { [weak self] raw in
            guard let self, let count = raw as? Int else { return }
            self.detail.totalComments = count
            self.commentBarButton.setCount(count)
        }
    }

    // MARK: - User Actions

    @objc private func handleBack() {
        onDismiss()
    }

    @objc private func handleLongPressBack(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        onDismissToHome()
    }

    @objc private func handleBookmarkTap() {
        toggleBookmark(isPrivate: false)
    }

    func triggerToggleBookmarkFromKeyboard() {
        toggleBookmark(isPrivate: false)
    }

    func triggerSaveFromKeyboard() {
        handleSaveTap()
    }

    @objc private func handleBookmarkLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "公开收藏", style: .default) { [weak self] _ in
            self?.toggleBookmark(isPrivate: false)
        })
        sheet.addAction(UIAlertAction(title: "私密收藏", style: .default) { [weak self] _ in
            self?.toggleBookmark(isPrivate: true)
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = bookmarkButton
            pop.sourceRect = bookmarkButton.bounds
        }
        present(sheet, animated: true)
    }

    @discardableResult
    private func toggleBookmark(isPrivate: Bool) -> Bool {
        detail.isBookmarked.toggle()
        updateBookmarkAppearance()
        onBookmarkChanged(artworkID, detail.isBookmarked)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIView.animate(springDuration: 0.32, bounce: 0.25) {
            self.bookmarkButton.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
        } completion: { _ in
            UIView.animate(springDuration: 0.28, bounce: 0.2) {
                self.bookmarkButton.transform = .identity
            }
        }
        channel.invokeMethod("bookmark", arguments: ["id": artworkID, "private": isPrivate])
        return detail.isBookmarked
    }

    @objc private func handleSaveTap() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if detail.isUgoira {
            channel.invokeMethod("exportUgoiraGIF", arguments: artworkID)
        } else {
            channel.invokeMethod("save", arguments: ["id": artworkID, "page": 0])
        }
    }

    @objc private func handleOpenComments() {
        let commentsVC = ArtworkCommentsSheetController(
            artworkID: artworkID,
            translationContext: currentTranslationContext
        )
        let nav = UINavigationController(rootViewController: commentsVC)
        nav.view.backgroundColor = .clear
        if UIDevice.current.isPadOrMac {
            let transition = PadBottomGlassSheetTransition(preferredWidth: 520)
            padCommentsSheetTransition = transition
            nav.modalPresentationStyle = .custom
            nav.transitioningDelegate = transition
        } else {
            nav.modalPresentationStyle = .pageSheet
            if let sheet = nav.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
                sheet.prefersScrollingExpandsWhenScrolledToEdge = true
                sheet.preferredCornerRadius = 28
            }
        }
        present(nav, animated: true)
    }

    // MARK: - AI Translation

    private var currentTranslationContext: TranslationContext {
        let isR18 = detail.isNsfw || detail.tags.contains {
            let low = $0.name.lowercased()
            return low == "r-18" || low == "r-18g" || low.contains("r-18")
        }
        let knownTags = detail.tags.prefix(6).map { tag -> String in
            if let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines), !official.isEmpty {
                return official
            }
            if let ai = aiTranslatedTags[tag.name], !ai.isEmpty {
                return ai
            }
            return tag.name
        }
        return TranslationContext(artworkTitle: detail.title, knownTags: knownTags, isR18: isR18)
    }

    private func cancelTranslations() {
        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        captionTranslationHandle?.cancel()
        captionTranslationHandle = nil
        tagTranslationHandles.forEach { $0.cancel() }
        tagTranslationHandles.removeAll()
        // Allow `viewDidAppear` -> `triggerDetailTranslationsIfNeeded()` to retry any field
        // whose translation was still in flight when the view disappeared.
        if translatedTitle == nil {
            lastTranslatedTitleSource = ""
        }
        if translatedCaption == nil {
            lastTranslatedCaptionSource = ""
        }
        if aiTranslatedTags.isEmpty {
            lastTranslatedTagKey = ""
        }
    }

    private func handleTranslationStateChanged() {
        lastTranslatedTitleSource = ""
        lastTranslatedCaptionSource = ""
        lastTranslatedTagKey = ""
        if !TranslationService.shared.canTranslate {
            cancelTranslations()
            translatedTitle = nil
            translatedCaption = nil
            aiTranslatedTags.removeAll()
            showingOriginalTranslation = false
        }
        renderDetails()
    }

    @objc private func handleToggleTranslation() {
        showingOriginalTranslation.toggle()
        TranslationRevealAnimator.updateToggleButton(translationToggleButton, showingOriginal: showingOriginalTranslation)
        applyCurrentTitlePresentation(animated: true)
        applyCurrentCaptionPresentation(originalCaption: stripHTML(detail.caption), animated: true)
        tagsContainer.configure(
            tags: detail.tags,
            aiTranslations: aiTranslatedTags,
            preferTranslatedOnly: TranslationService.shared.isFeatureAvailable && !showingOriginalTranslation,
            palette: currentPalette,
            traitCollection: traitCollection
        )
    }

    private func updateTranslationToggleVisibility() {
        let hasAnyTranslatedContent = (translatedTitle != nil)
            || (translatedCaption != nil)
            || !aiTranslatedTags.isEmpty
            || detail.tags.contains { !($0.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
        let shouldShow = TranslationService.shared.isFeatureAvailable
            && (TranslationService.shared.canTranslate || hasAnyTranslatedContent)
            && hasAnyTranslatedContent
        translationToggleButton.isHidden = !shouldShow
        TranslationRevealAnimator.updateToggleButton(translationToggleButton, showingOriginal: showingOriginalTranslation)
    }

    private func applyCurrentTitlePresentation(animated: Bool) {
        titleLabel.isHidden = detail.title.isEmpty
        guard !detail.title.isEmpty else {
            originalTitleLabel.isHidden = true
            return
        }
        if let translated = translatedTitle, TranslationService.shared.isFeatureAvailable {
            TranslationRevealAnimator.applyDetailTitleShift(
                primaryLabel: titleLabel,
                originalSubtitleLabel: originalTitleLabel,
                translatedText: translated,
                originalText: detail.title,
                showingOriginal: showingOriginalTranslation,
                animated: animated,
                layoutContainer: detailsStack
            )
        } else {
            titleLabel.text = detail.title
            originalTitleLabel.text = nil
            originalTitleLabel.isHidden = true
        }
    }

    private func applyCurrentCaptionPresentation(originalCaption: String, animated: Bool) {
        guard !originalCaption.isEmpty else { return }
        if !showingOriginalTranslation,
           TranslationService.shared.isFeatureAvailable,
           let translated = translatedCaption,
           !translated.isEmpty {
            TranslationRevealAnimator.applyMagicSweep(to: captionLabel, newText: translated, animated: animated)
        } else {
            TranslationRevealAnimator.applyMagicSweep(to: captionLabel, newText: originalCaption, animated: animated)
        }
    }

    private func triggerDetailTranslationsIfNeeded() {
        guard TranslationService.shared.canTranslate else { return }
        let context = currentTranslationContext

        // 1) Artwork Title (P0 Critical — instant dispatch)
        let rawTitle = detail.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawTitle.isEmpty && rawTitle != lastTranslatedTitleSource {
            lastTranslatedTitleSource = rawTitle
            titleTranslationHandle?.cancel()
            titleTranslationHandle = TranslationService.shared.translate(
                text: rawTitle,
                priority: .critical,
                context: TranslationContext(artworkTitle: nil, knownTags: context.knownTags, isR18: context.isR18)
            ) { [weak self] result in
                guard let self, self.detail.title.trimmingCharacters(in: .whitespacesAndNewlines) == rawTitle else { return }
                if case .translated(let translated, let fromCache) = result, translated != rawTitle {
                    self.translatedTitle = translated
                    self.updateTranslationToggleVisibility()
                    if !self.showingOriginalTranslation {
                        self.applyCurrentTitlePresentation(animated: !fromCache)
                    }
                }
            }
        }

        // 2) Artwork Caption (Progressive P0 chunk 0 + P1 concurrent chunks)
        let cleanCaption = stripHTML(detail.caption).trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanCaption.isEmpty && cleanCaption != lastTranslatedCaptionSource {
            lastTranslatedCaptionSource = cleanCaption
            captionTranslationHandle?.cancel()
            captionTranslationHandle = TranslationService.shared.translateLongText(
                text: cleanCaption,
                context: context
            ) { [weak self] translated, fromCache, _ in
                guard let self, stripHTML(self.detail.caption).trimmingCharacters(in: .whitespacesAndNewlines) == cleanCaption else { return }
                self.translatedCaption = translated
                self.updateTranslationToggleVisibility()
                if !self.showingOriginalTranslation {
                    self.applyCurrentCaptionPresentation(originalCaption: cleanCaption, animated: !fromCache)
                }
            }
        }

        // 3) Missing Tag Translations (P1 micro-batch; only for tags lacking official `translatedName`)
        let tagKey = detail.tags.map(\.name).joined(separator: "|")
        if !detail.tags.isEmpty && tagKey != lastTranslatedTagKey {
            lastTranslatedTagKey = tagKey
            tagTranslationHandles.forEach { $0.cancel() }
            tagTranslationHandles.removeAll()

            for tag in detail.tags {
                let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard official.isEmpty else { continue }
                let handle = TranslationService.shared.translate(
                    text: tag.name,
                    priority: .high,
                    context: TranslationContext(artworkTitle: detail.title, knownTags: [], isR18: context.isR18)
                ) { [weak self] result in
                    guard let self else { return }
                    if case .translated(let translated, _) = result, !translated.isEmpty {
                        self.aiTranslatedTags[tag.name] = translated
                        self.updateTranslationToggleVisibility()
                        if !self.showingOriginalTranslation {
                            self.tagsContainer.configure(
                                tags: self.detail.tags,
                                aiTranslations: self.aiTranslatedTags,
                                preferTranslatedOnly: true,
                                palette: self.currentPalette,
                                traitCollection: self.traitCollection
                            )
                        }
                    }
                }
                tagTranslationHandles.append(handle)
            }
        }
    }

    private func presentReportSheet() {
        let sheet = UIAlertController(title: "举报作品", message: nil, preferredStyle: .actionSheet)
        for reason in ["不当或违规内容", "侵犯版权或盗图", "AI 生成未标注", "垃圾广告信息"] {
            sheet.addAction(UIAlertAction(title: reason, style: .destructive) { [weak self] _ in
                guard let self else { return }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                self.channel.invokeMethod("submitReport", arguments: ["id": self.artworkID, "reason": reason])
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = moreButton
            pop.sourceRect = moreButton.bounds
        }
        present(sheet, animated: true)
    }

    @objc private func handleShareTap() {
        presentShareSheet(from: shareButton)
    }

    private func presentShareSheet(from sourceView: UIView) {
        let url = URL(string: "https://www.pixiv.net/artworks/\(artworkID)")!
        let activity = UIActivityViewController(activityItems: [detail.title, url], applicationActivities: nil)
        if let pop = activity.popoverPresentationController {
            pop.sourceView = sourceView
            pop.sourceRect = sourceView.bounds
        }
        present(activity, animated: true)
    }

    @objc private func handleOpenAuthor() {
        let profileVC = UserProfileViewController(
            userId: detail.authorId,
            initialName: detail.authorName,
            initialAvatarPath: detail.authorAvatarPath,
            initialAvatarUrl: detail.authorAvatarUrl,
            initialFollowed: detail.isFollowed
        )
        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        present(nav, animated: true)
    }

    @objc private func handleToggleFollow() {
        detail.isFollowed.toggle()
        UISelectionFeedbackGenerator().selectionChanged()
        updateFollowAppearance()
        channel.invokeMethod("followAuthor", arguments: ["id": detail.authorId, "follow": detail.isFollowed])
    }

    @objc private func handleImageTap(_ gesture: UITapGestureRecognizer) {
        guard let tappedContainer = gesture.view else { return }
        let tappedIndex = tappedContainer.tag
        guard !detail.pages.isEmpty else { return }
        let safeIndex = min(max(0, tappedIndex), detail.pages.count - 1)
        let zoomOriginal = detail.zoomIsOriginal == true
        let viewer = ArtworkZoomViewController(
            pages: detail.pages,
            initialIndex: safeIndex,
            isBookmarked: detail.isBookmarked,
            preferOriginal: zoomOriginal,
            hideHDToggle: zoomOriginal,
            callbacks: .init(
                onSavePage: { [weak self] pageIndex in
                    guard let self else { return }
                    self.channel.invokeMethod("save", arguments: ["id": self.artworkID, "page": pageIndex])
                },
                onToggleBookmark: { [weak self] in
                    self?.toggleBookmark(isPrivate: false) ?? false
                },
                onSharePage: { [weak self] _, sourceView in
                    self?.presentShareSheet(from: sourceView)
                }
            )
        )
        viewer.modalPresentationStyle = .fullScreen
        let zoomOptions = UIViewController.Transition.ZoomOptions()
        viewer.preferredTransition = .zoom(options: zoomOptions) { [weak self, weak tappedContainer] _ in
            guard let self else { return tappedContainer }
            if self.pageImageViews.indices.contains(safeIndex) {
                let iv = self.pageImageViews[safeIndex]
                if iv.image != nil && iv.alpha > 0.1 {
                    return iv
                }
            }
            return tappedContainer
        }
        present(viewer, animated: true)
    }

    // MARK: - Scroll Auto-Hide Bottom Bar, Quick Jump & Related Pagination

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === phoneScrollView {
            updateJumpButtonState(animated: true)
            updateVisibleMediaPages(force: false)
            updateVisibleRelatedCards(force: false)
            checkRelatedFillAndPagination()
        } else if scrollView === padLeftScroll {
            updateVisibleMediaPages(force: false)
        } else if scrollView === padRightScroll {
            updateVisibleRelatedCards(force: false)
            checkRelatedFillAndPagination()
        }

        let minY = -scrollView.contentInset.top
        let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
        let y = scrollView.contentOffset.y
        let scrollableRange = maxY - minY

        // Ignore rubber-band overscroll past top/bottom edges so hitting the bottom never
        // bounces `delta` back and forth and toggles the floating bottom bar.
        let prevY: CGFloat
        if scrollView === phoneScrollView {
            prevY = lastPhoneScrollY
        } else if scrollView === padLeftScroll {
            prevY = lastPadLeftScrollY
        } else {
            prevY = lastPadRightScrollY
        }

        guard scrollableRange >= 48, y >= minY && y <= maxY else {
            let clamped = min(max(y, minY), maxY)
            if scrollView === phoneScrollView {
                lastPhoneScrollY = clamped
            } else if scrollView === padLeftScroll {
                lastPadLeftScrollY = clamped
            } else {
                lastPadRightScrollY = clamped
            }
            if scrollableRange < 48 {
                setBottomBarHidden(false)
            }
            return
        }

        let delta = y - prevY
        if scrollView === phoneScrollView {
            lastPhoneScrollY = y
        } else if scrollView === padLeftScroll {
            lastPadLeftScrollY = y
        } else {
            lastPadRightScrollY = y
        }

        if y < minY + 60 {
            setBottomBarHidden(false)
        } else if delta > 14 {
            setBottomBarHidden(true)
        } else if delta < -10 {
            setBottomBarHidden(false)
        }
    }

    private func setBottomBarHidden(_ hidden: Bool) {
        guard hidden != bottomBarHidden else { return }
        bottomBarHidden = hidden
        UIView.animate(springDuration: 0.36, bounce: 0.12) {
            self.bottomBar.alpha = hidden ? 0 : 1
            self.bottomBar.transform = hidden ? CGAffineTransform(translationX: 0, y: 24) : .identity
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if scrollView === phoneScrollView || scrollView === padLeftScroll {
            isJumpingToDetails = false
            if isTwoColumnActive || !wasInDetailsZone {
                updateVisibleMediaPages(force: true)
            }
        }
        if scrollView === phoneScrollView || scrollView === padRightScroll {
            updateVisibleRelatedCards(force: true)
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate else { return }
        if scrollView === phoneScrollView || scrollView === padLeftScroll {
            isJumpingToDetails = false
            if isTwoColumnActive || !wasInDetailsZone {
                updateVisibleMediaPages(force: true)
            }
        }
        if scrollView === phoneScrollView || scrollView === padRightScroll {
            updateVisibleRelatedCards(force: true)
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        if scrollView === phoneScrollView || scrollView === padLeftScroll {
            isJumpingToDetails = false
            if isTwoColumnActive || !wasInDetailsZone {
                updateVisibleMediaPages(force: true)
            }
        }
        if scrollView === phoneScrollView || scrollView === padRightScroll {
            updateVisibleRelatedCards(force: true)
        }
    }

    private func stripHTML(_ html: String) -> String {
        guard !html.isEmpty else { return "" }
        let replaced = html
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        return replaced.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Related Artworks Shimmer Skeleton Grid (GPU-Accelerated, Zero CPU Overhead)

private final class RelatedSkeletonGridView: UIView {
    var columns: Int = 2 {
        didSet {
            guard columns != oldValue else { return }
            rebuildCardsIfNeeded()
            lastLayoutWidth = -1
            setNeedsLayout()
        }
    }

    private var skeletonCards: [UIView] = []
    private var shimmerLayers: [CAGradientLayer] = []
    private var heightConstraint: NSLayoutConstraint!
    private var lastLayoutWidth: CGFloat = -1
    private var isShimmering = false
    private var isCollapsed = false

    private static let aspectPresets: [CGFloat] = [1.32, 0.88, 1.18, 0.96, 1.42, 0.84, 1.15, 1.28, 0.92]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        heightConstraint = heightAnchor.constraint(equalToConstant: 360)
        // Priority 999 avoids unsatisfiable conflicts with UIStackView's `UISV-hiding` (height == 0 @ 1000).
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
        rebuildCardsIfNeeded()
    }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        isHidden = collapsed
        heightConstraint.isActive = !collapsed
        if !collapsed {
            lastLayoutWidth = -1
            setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            updateShimmerColors()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && !isHidden && isShimmering {
            applyShimmerAnimations()
        } else if window == nil {
            shimmerLayers.forEach { $0.removeAllAnimations() }
        }
    }

    func startShimmer() {
        isShimmering = true
        if window != nil && !isHidden {
            applyShimmerAnimations()
        }
    }

    func stopShimmer() {
        isShimmering = false
        shimmerLayers.forEach { $0.removeAllAnimations() }
    }

    private func rebuildCardsIfNeeded() {
        let desiredCount = columns >= 3 ? 9 : 6
        guard skeletonCards.count != desiredCount else { return }
        skeletonCards.forEach { $0.removeFromSuperview() }
        skeletonCards.removeAll()
        shimmerLayers.removeAll()

        let radius: CGFloat = columns >= 3 ? 14 : 12
        for _ in 0..<desiredCount {
            let card = UIView()
            card.backgroundColor = .tertiarySystemFill
            card.layer.cornerRadius = radius
            card.layer.cornerCurve = .continuous
            card.clipsToBounds = true

            let shimmer = CAGradientLayer()
            shimmer.startPoint = CGPoint(x: 0.0, y: 0.28)
            shimmer.endPoint = CGPoint(x: 1.0, y: 0.72)
            shimmer.locations = [-1.5, -1.12, -0.75, -0.38, 0.0]
            card.layer.addSublayer(shimmer)

            addSubview(card)
            skeletonCards.append(card)
            shimmerLayers.append(shimmer)
        }
        updateShimmerColors()
        if isShimmering && window != nil && !isHidden {
            applyShimmerAnimations()
        }
    }

    private func updateShimmerColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let clear = UIColor.clear.cgColor
        let shoulder = (dark ? UIColor.white.withAlphaComponent(0.035) : UIColor.white.withAlphaComponent(0.11)).cgColor
        let peak = (dark ? UIColor.white.withAlphaComponent(0.085) : UIColor.white.withAlphaComponent(0.26)).cgColor
        for layer in shimmerLayers {
            layer.colors = [clear, shoulder, peak, shoulder, clear]
        }
    }

    private func applyShimmerAnimations() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        for (idx, layer) in shimmerLayers.enumerated() {
            layer.removeAnimation(forKey: "skeletonShimmer")
            let anim = CABasicAnimation(keyPath: "locations")
            anim.fromValue = [-1.5, -1.12, -0.75, -0.38, 0.0]
            anim.toValue = [1.0, 1.38, 1.75, 2.12, 2.5]
            anim.duration = 1.9
            anim.beginTime = CACurrentMediaTime() + Double(idx % 3) * 0.14
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            anim.repeatCount = .infinity
            anim.isRemovedOnCompletion = false
            layer.add(anim, forKey: "skeletonShimmer")
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !isCollapsed, !isHidden else { return }
        let width = bounds.width
        guard width > 20 else { return }
        if abs(width - lastLayoutWidth) < 0.5 {
            for (card, shimmer) in zip(skeletonCards, shimmerLayers) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                shimmer.frame = card.bounds
                CATransaction.commit()
            }
            return
        }
        lastLayoutWidth = width

        let cols = max(1, columns)
        let spacing: CGFloat = cols >= 3 ? 10 : 8
        let cardW = floor((width - CGFloat(cols - 1) * spacing) / CGFloat(cols))
        var colHeights = Array(repeating: CGFloat(0), count: cols)

        for (i, card) in skeletonCards.enumerated() {
            let col = colHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            let ratio = Self.aspectPresets[i % Self.aspectPresets.count]
            let cardH = round(cardW * ratio)
            let x = CGFloat(col) * (cardW + spacing)
            let y = colHeights[col]
            card.frame = CGRect(x: x, y: y, width: cardW, height: cardH)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shimmerLayers[i].frame = card.bounds
            CATransaction.commit()
            colHeights[col] = y + cardH + spacing
        }

        let totalH = max(0, (colHeights.max() ?? 0) - spacing)
        if abs(heightConstraint.constant - totalH) > 0.5 {
            heightConstraint.constant = totalH
        }
    }
}

// MARK: - Related Artworks Subtle Empty View (`———— 暂无 ————`)

private final class RelatedEmptyStateView: UIView {
    private let leftLine = UIView()
    private let rightLine = UIView()
    private let label = UILabel()
    private var heightConstraint: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        translatesAutoresizingMaskIntoConstraints = false

        leftLine.backgroundColor = .quaternaryLabel
        rightLine.backgroundColor = .quaternaryLabel
        leftLine.translatesAutoresizingMaskIntoConstraints = false
        rightLine.translatesAutoresizingMaskIntoConstraints = false

        label.text = "暂无"
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .tertiaryLabel
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leftLine)
        addSubview(label)
        addSubview(rightLine)

        heightConstraint = heightAnchor.constraint(equalToConstant: 72)
        heightConstraint.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            heightConstraint,

            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),

            leftLine.trailingAnchor.constraint(equalTo: label.leadingAnchor, constant: -14),
            leftLine.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            leftLine.widthAnchor.constraint(equalToConstant: 44),
            leftLine.heightAnchor.constraint(equalToConstant: 0.75),

            rightLine.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 14),
            rightLine.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            rightLine.widthAnchor.constraint(equalToConstant: 44),
            rightLine.heightAnchor.constraint(equalToConstant: 0.75),
        ])
    }

    func setCollapsed(_ collapsed: Bool) {
        isHidden = collapsed
        heightConstraint.isActive = !collapsed
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - Waterfall Masonry Related Artworks Grid (Zero Nested Scroll Bounce, Staged & Viewport On-Demand Loading)

private final class RelatedMasonryGridView: UIView {
    enum LoadMode {
        case cacheOnly
        case leadBatch(limit: Int)
        case viewport
    }

    var columns: Int = 2 {
        didSet {
            guard columns != oldValue else { return }
            lastLayoutWidth = -1
            setNeedsLayout()
        }
    }

    var onSelectItem: (([ArtworkCardItem], Int) -> Void)?
    var onLeadBatchSettled: (() -> Void)?

    private var items: [ArtworkCardItem] = []
    private var cardViews: [UIView] = []
    private var cardImageViews: [UIImageView] = []
    private var thumbViews: [Int: UIView] = [:]
    private var cardTokens: [Int: UUID] = [:]
    private var settledIndices = Set<Int>()
    private var loadGeneration = 0
    private var nsfwMode: String = "mask"
    private var heightConstraint: NSLayoutConstraint!
    private var lastLayoutWidth: CGFloat = -1
    private var lastItemCount: Int = -1
    private var isCollapsed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        heightConstraint = heightAnchor.constraint(equalToConstant: 0)
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
    }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
        isHidden = collapsed
        heightConstraint.isActive = !collapsed
        if !collapsed {
            lastLayoutWidth = -1
            setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        cardTokens.values.forEach { NativeArtworkImageLoader.shared.cancel($0) }
    }

    func sourceImageView(for id: Int) -> UIView? {
        thumbViews[id]
    }

    func areLeadCardsSettled(limit: Int) -> Bool {
        let target = min(limit, items.count)
        guard target > 0 else { return true }
        for idx in 0..<target {
            if !settledIndices.contains(idx) {
                return false
            }
        }
        return true
    }

    func configure(items: [ArtworkCardItem], columns: Int, nsfwMode: String) {
        if self.items == items && self.columns == columns && self.nsfwMode == nsfwMode {
            return
        }
        loadGeneration += 1
        cardTokens.values.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        cardTokens.removeAll()
        settledIndices.removeAll()
        thumbViews.removeAll()
        cardImageViews.removeAll()
        cardViews.forEach { $0.removeFromSuperview() }
        cardViews.removeAll()

        self.items = items
        self.columns = max(1, columns)
        self.nsfwMode = nsfwMode
        lastLayoutWidth = -1
        lastItemCount = -1

        for (idx, item) in items.enumerated() {
            let (card, iv) = buildCard(for: item, index: idx)
            addSubview(card)
            cardViews.append(card)
            cardImageViews.append(iv)
        }
        recalculateFrames(width: bounds.width)
    }

    func append(items newItems: [ArtworkCardItem]) {
        guard !newItems.isEmpty else { return }
        let startIndex = items.count
        items.append(contentsOf: newItems)
        for (offset, item) in newItems.enumerated() {
            let (card, iv) = buildCard(for: item, index: startIndex + offset)
            addSubview(card)
            cardViews.append(card)
            cardImageViews.append(iv)
        }
        lastItemCount = -1
        recalculateFrames(width: bounds.width)
    }

    /// Viewport-driven & staged on-demand loader for related artwork thumbnails:
    /// - `.cacheOnly` (iPad Stage 1): zero network work; only applies RAM-cached hits.
    /// - `.leadBatch(limit: 6)` (iPad Stage 2): loads only the first 6 cards at high priority.
    /// - `.viewport` (iPad Stage 3 & iPhone): loads only visible cards (+ prefetch margin),
    ///   cancels offscreen in-flight downloads, and evicts distant bitmaps so large NSFW
    ///   related feeds never starve artwork scrolling or blow up memory.
    func updateVisibleCards(in scrollView: UIScrollView, mode: LoadMode) {
        guard !isCollapsed, !isHidden, !items.isEmpty else { return }
        let count = items.count
        let visibleInSelf = convert(scrollView.bounds, from: scrollView)
        let hasValidGeometry = visibleInSelf.height > 20 && bounds.width > 20
        let loadMinY = visibleInSelf.minY - 160
        let loadMaxY = visibleInSelf.maxY + 280
        let cancelMinY = visibleInSelf.minY - 320
        let cancelMaxY = visibleInSelf.maxY + 460
        let evictMinY = visibleInSelf.minY - 1100
        let evictMaxY = visibleInSelf.maxY + 1300

        var desiredLoad: [(index: Int, priority: Bool)] = []
        var keepInFlight = Set<Int>()
        var keepResident = Set<Int>()

        switch mode {
        case .cacheOnly:
            return
        case .leadBatch(let limit):
            let cap = min(limit, count)
            for idx in 0..<cap {
                desiredLoad.append((idx, true))
                keepInFlight.insert(idx)
                keepResident.insert(idx)
            }
        case .viewport:
            for idx in 0..<count where cardViews.indices.contains(idx) {
                let frame = cardViews[idx].frame
                if !hasValidGeometry || frame.height <= 1 {
                    if idx < 6 {
                        desiredLoad.append((idx, true))
                        keepInFlight.insert(idx)
                        keepResident.insert(idx)
                    }
                    continue
                }
                if frame.maxY >= evictMinY && frame.minY <= evictMaxY {
                    keepResident.insert(idx)
                }
                if frame.maxY >= cancelMinY && frame.minY <= cancelMaxY {
                    keepInFlight.insert(idx)
                }
                if frame.maxY >= loadMinY && frame.minY <= loadMaxY {
                    let isOnScreen = frame.maxY >= visibleInSelf.minY && frame.minY <= visibleInSelf.maxY
                    desiredLoad.append((idx, isOnScreen))
                }
            }
        }

        // Cancel offscreen downloads and evict far-away decoded textures.
        for (idx, token) in cardTokens where !keepInFlight.contains(idx) {
            NativeArtworkImageLoader.shared.cancel(token)
            cardTokens.removeValue(forKey: idx)
        }
        if case .viewport = mode, hasValidGeometry {
            for idx in 0..<count where !keepResident.contains(idx) && cardImageViews.indices.contains(idx) {
                let iv = cardImageViews[idx]
                if iv.image != nil {
                    iv.image = nil
                    iv.alpha = 0
                }
            }
        }

        // Prioritize strictly visible cards ahead of prefetch margin cards.
        desiredLoad.sort { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority }
            return lhs.index < rhs.index
        }
        for target in desiredLoad {
            ensureCardLoaded(at: target.index, priority: target.priority)
        }
    }

    private func ensureCardLoaded(at index: Int, priority: Bool) {
        guard items.indices.contains(index), cardImageViews.indices.contains(index) else { return }
        let item = items[index]
        let iv = cardImageViews[index]
        let effectiveMode = item.nsfw ? nsfwMode : "show"
        if effectiveMode == "replace" {
            settledIndices.insert(index)
            return
        }
        if iv.image != nil {
            settledIndices.insert(index)
            return
        }
        guard cardTokens[index] == nil else { return }

        let needsBlur = effectiveMode == "mask"
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur
        ) {
            iv.setArtworkImage(cached, animated: false)
            markSettled(index)
            return
        }

        let gen = loadGeneration
        if let token = NativeArtworkImageLoader.shared.loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            priority: priority,
            completion: { [weak self, weak iv] image in
                guard let self, self.loadGeneration == gen else { return }
                self.cardTokens.removeValue(forKey: index)
                if let iv, let image {
                    iv.setArtworkImage(image, animated: true)
                }
                self.markSettled(index)
            }
        ) {
            cardTokens[index] = token
        } else {
            markSettled(index)
        }
    }

    private func markSettled(_ index: Int) {
        let wasSettled = settledIndices.contains(index)
        settledIndices.insert(index)
        if !wasSettled && index < 6 && areLeadCardsSettled(limit: 6) {
            onLeadBatchSettled?()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !isCollapsed, !isHidden else { return }
        recalculateFrames(width: bounds.width)
    }

    private func recalculateFrames(width: CGFloat) {
        guard width > 20 else { return }
        if abs(width - lastLayoutWidth) < 0.5 && items.count == lastItemCount {
            return
        }
        lastLayoutWidth = width
        lastItemCount = items.count

        guard !items.isEmpty else {
            if heightConstraint.constant != 0 {
                heightConstraint.constant = 0
            }
            return
        }

        let cols = max(1, columns)
        let spacing: CGFloat = cols >= 3 ? 10 : 8
        let cardW = floor((width - CGFloat(cols - 1) * spacing) / CGFloat(cols))
        var colHeights = Array(repeating: CGFloat(0), count: cols)

        for (i, item) in items.enumerated() where cardViews.indices.contains(i) {
            let col = colHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            let rawRatio = CGFloat(max(item.height, 1)) / CGFloat(max(item.width, 1))
            let ratio = min(max(rawRatio, 0.55), 2.15)
            let cardH = round(cardW * ratio)
            let x = CGFloat(col) * (cardW + spacing)
            let y = colHeights[col]
            cardViews[i].frame = CGRect(x: x, y: y, width: cardW, height: cardH)
            colHeights[col] = y + cardH + spacing
        }

        let totalH = max(0, (colHeights.max() ?? 0) - spacing)
        if abs(heightConstraint.constant - totalH) > 0.5 {
            heightConstraint.constant = totalH
        }
    }

    private func buildCard(for item: ArtworkCardItem, index: Int) -> (UIView, UIImageView) {
        let radius: CGFloat = columns >= 3 ? 14 : 12
        let card = UIView()
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = radius
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor
        card.clipsToBounds = true

        // Wrap both image and NSFW starry mask so `.zoom` dismissal retains the mask on frame 0.
        let mediaContainer = UIView()
        mediaContainer.frame = card.bounds
        mediaContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mediaContainer.clipsToBounds = true
        mediaContainer.layer.cornerRadius = radius
        mediaContainer.layer.cornerCurve = .continuous
        mediaContainer.isUserInteractionEnabled = false
        card.addSubview(mediaContainer)
        thumbViews[item.id] = mediaContainer

        let iv = UIImageView()
        iv.frame = mediaContainer.bounds
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.isUserInteractionEnabled = false
        mediaContainer.addSubview(iv)

        let maskView = NsfwStarMaskView()
        maskView.frame = mediaContainer.bounds
        maskView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let effectiveMode = item.nsfw ? nsfwMode : "show"
        maskView.apply(mode: effectiveMode, seed: item.id)
        mediaContainer.addSubview(maskView)

        if item.pageCount > 1 {
            // Lightweight translucent capsule avoids per-card live UIBlurEffect compositor passes during scroll.
            let badge = UIView()
            badge.backgroundColor = UIColor.black.withAlphaComponent(0.56)
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.clipsToBounds = true
            badge.layer.cornerRadius = 9
            badge.layer.cornerCurve = .continuous
            badge.isUserInteractionEnabled = false
            let lbl = UILabel()
            lbl.text = "\(item.pageCount)"
            lbl.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            lbl.textColor = .white
            lbl.translatesAutoresizingMaskIntoConstraints = false
            badge.addSubview(lbl)
            card.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
                badge.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
                lbl.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: 6),
                lbl.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -6),
                lbl.topAnchor.constraint(equalTo: badge.topAnchor, constant: 2),
                lbl.bottomAnchor.constraint(equalTo: badge.bottomAnchor, constant: -2),
            ])
        }

        let tapBtn = UIButton(type: .custom)
        tapBtn.frame = card.bounds
        tapBtn.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tapBtn.backgroundColor = .clear
        tapBtn.accessibilityLabel = item.title.isEmpty ? "相关作品 \(item.id)" : item.title
        tapBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onSelectItem?(self.items, index)
        }, for: .touchUpInside)
        card.addSubview(tapBtn)

        let needsBlur = effectiveMode == "mask"
        if effectiveMode == "replace" {
            iv.isHidden = true
            settledIndices.insert(index)
        } else if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur
        ) {
            // Synchronous RAM cache hit is free; network loads are deferred to `updateVisibleCards`.
            iv.setArtworkImage(cached, animated: false)
            settledIndices.insert(index)
        } else {
            iv.image = nil
            iv.alpha = 0
        }
        return (card, iv)
    }
}

// MARK: - Bottom Bar Native SF Symbol Comment Button + Compact Count Badge

private final class CommentCountBarButton: UIControl {
    private let iconView = UIImageView()
    private let countLabel = UILabel()
    private var iconCenterXConstraint: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button

        iconView.image = UIImage(
            systemName: "bubble.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18.5, weight: .medium)
        )
        iconView.tintColor = .label
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        let baseFont = UIFont.systemFont(ofSize: 10.5, weight: .bold)
        if let roundedDesc = baseFont.fontDescriptor.withDesign(.rounded) {
            countLabel.font = UIFont(descriptor: roundedDesc, size: 10.5)
        } else {
            countLabel.font = baseFont
        }
        countLabel.textColor = .label
        countLabel.textAlignment = .left
        countLabel.isHidden = true
        countLabel.isUserInteractionEnabled = false
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        iconCenterXConstraint = iconView.centerXAnchor.constraint(equalTo: centerXAnchor)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 48),
            heightAnchor.constraint(equalToConstant: 44),

            iconCenterXConstraint,
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),

            countLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: -2),
            countLabel.topAnchor.constraint(equalTo: iconView.topAnchor, constant: -5),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.55 : 1.0
        }
    }

    func setCount(_ count: Int) {
        guard count > 0 else {
            countLabel.text = nil
            countLabel.isHidden = true
            iconCenterXConstraint.constant = 0
            return
        }
        let formatted: String
        if count <= 100 {
            formatted = "\(count)"
        } else if count < 1000 {
            formatted = "\((count / 100) * 100)+"
        } else if count < 10_000 {
            let tenths = (count % 1000) / 100
            formatted = tenths > 0 ? "\(count / 1000).\(tenths)k" : "\(count / 1000)k"
        } else {
            formatted = "\(count / 1000)k"
        }
        countLabel.text = formatted
        countLabel.isHidden = false
        iconCenterXConstraint.constant = -4
    }
}

// MARK: - Harmonious Dynamic-Palette Wrapping Tag Chips

private final class TagWrapView: UIView {
    var onSelectTag: ((String) -> Void)?
    private var buttons: [UIButton] = []
    private var currentTags: [ArtworkDetailPayload.TagItem] = []
    private var currentAITranslations: [String: String] = [:]
    private var preferTranslatedOnly: Bool = false
    private var cachedWidth: CGFloat = -1
    private var cachedHeight: CGFloat = 0
    private var cachedButtonSizes: [CGSize] = []

    func configure(
        tags: [ArtworkDetailPayload.TagItem],
        aiTranslations: [String: String] = [:],
        preferTranslatedOnly: Bool = false,
        palette: ArtworkDynamicPalette,
        traitCollection: UITraitCollection
    ) {
        let sameData = tags == currentTags
            && aiTranslations == currentAITranslations
            && preferTranslatedOnly == self.preferTranslatedOnly
            && buttons.count == tags.count
        if sameData {
            applyPalette(palette, traitCollection: traitCollection)
            return
        }
        currentTags = tags
        currentAITranslations = aiTranslations
        self.preferTranslatedOnly = preferTranslatedOnly
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        cachedButtonSizes.removeAll()

        for tag in tags {
            let btn = UIButton(type: .system)
            btn.configuration = makeTagConfiguration(for: tag, palette: palette, traitCollection: traitCollection)
            btn.addAction(UIAction { [weak self] _ in
                self?.onSelectTag?(tag.name)
            }, for: .touchUpInside)
            addSubview(btn)
            buttons.append(btn)
            let intrinsic = btn.intrinsicContentSize
            cachedButtonSizes.append(
                CGSize(
                    width: ceil(intrinsic.width > 1 ? intrinsic.width : 48),
                    height: ceil(intrinsic.height > 1 ? intrinsic.height : 30)
                )
            )
        }
        cachedWidth = -1
        cachedHeight = computeHeight(forWidth: bounds.width > 0 ? bounds.width : 320)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    func applyPalette(_ palette: ArtworkDynamicPalette, traitCollection: UITraitCollection) {
        for (btn, tag) in zip(buttons, currentTags) {
            btn.configuration = makeTagConfiguration(for: tag, palette: palette, traitCollection: traitCollection)
        }
    }

    private func makeTagConfiguration(
        for tag: ArtworkDetailPayload.TagItem,
        palette: ArtworkDynamicPalette,
        traitCollection: UITraitCollection
    ) -> UIButton.Configuration {
        // Use `.plain()` with explicit dynamic background & hairline stroke instead of `.filled()`
        // so UIKit never composites muddy dark gray pills on top of Liquid Glass!
        var cfg = UIButton.Configuration.plain()
        cfg.cornerStyle = .capsule
        cfg.background.backgroundColor = palette.tagBackground.resolvedColor(with: traitCollection)
        cfg.background.strokeColor = palette.tagBorder.resolvedColor(with: traitCollection)
        cfg.background.strokeWidth = 0.5
        cfg.baseForegroundColor = palette.tagForeground.resolvedColor(with: traitCollection)
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ai = currentAITranslations[tag.name]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTranslated = !official.isEmpty ? official : ai
        if preferTranslatedOnly && !resolvedTranslated.isEmpty {
            cfg.title = "#\(resolvedTranslated)"
        } else {
            cfg.title = "#\(tag.name)"
        }
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .medium)
            return out
        }
        return cfg
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let maxWidth = bounds.width
        guard maxWidth > 0 else { return }
        if abs(maxWidth - cachedWidth) <= 0.5 && !buttons.isEmpty && buttons.first?.frame.height ?? 0 > 0 {
            return
        }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        let hSpacing: CGFloat = 8
        let vSpacing: CGFloat = 8

        for (i, button) in buttons.enumerated() {
            let size = cachedButtonSizes.indices.contains(i)
                ? cachedButtonSizes[i]
                : button.sizeThatFits(CGSize(width: maxWidth, height: 40))
            let w = min(size.width, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowHeight + vSpacing
                rowHeight = 0
            }
            button.frame = CGRect(x: x, y: y, width: w, height: size.height)
            x += w + hSpacing
            rowHeight = max(rowHeight, size.height)
        }
        let computedHeight = buttons.isEmpty ? 0 : (y + rowHeight)
        if abs(maxWidth - cachedWidth) > 0.5 || abs(computedHeight - cachedHeight) > 0.5 {
            cachedWidth = maxWidth
            cachedHeight = computedHeight
            invalidateIntrinsicContentSize()
        }
    }

    private func computeHeight(forWidth maxWidth: CGFloat) -> CGFloat {
        guard !buttons.isEmpty, maxWidth > 0 else { return 0 }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for (i, button) in buttons.enumerated() {
            let size = cachedButtonSizes.indices.contains(i)
                ? cachedButtonSizes[i]
                : button.sizeThatFits(CGSize(width: maxWidth, height: 40))
            let w = min(size.width, maxWidth)
            if x > 0 && x + w > maxWidth {
                x = 0
                y += rowHeight + 8
                rowHeight = 0
            }
            x += w + 8
            rowHeight = max(rowHeight, size.height)
        }
        return y + rowHeight
    }

    override var intrinsicContentSize: CGSize {
        let h: CGFloat
        if cachedWidth > 0 && abs(bounds.width - cachedWidth) <= 0.5 {
            h = cachedHeight
        } else {
            let w = bounds.width > 0 ? bounds.width : (cachedWidth > 0 ? cachedWidth : 320)
            h = computeHeight(forWidth: w)
        }
        return CGSize(width: UIView.noIntrinsicMetric, height: h)
    }
}

/// Scroll view subclass that yields downward pan gestures when already scrolled to the very top,
/// allowing UIKit's native `.zoom` interactive pull-down transition (or pager pull-down dismiss)
/// to begin seamlessly on frame 1 instead of rubber-banding into blank white top space.
private final class DetailScrollView: UIScrollView {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let atTop = contentOffset.y <= -contentInset.top + 1.5
            if atTop {
                let velocity = panGestureRecognizer.velocity(in: self)
                let translation = panGestureRecognizer.translation(in: self)
                let dy = abs(velocity.y) > 1 ? velocity.y : translation.y
                let dx = abs(velocity.x) > 1 ? velocity.x : translation.x
                if dy > 0 && abs(dy) >= abs(dx) {
                    return false
                }
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}
