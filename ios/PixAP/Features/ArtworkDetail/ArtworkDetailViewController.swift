import PixAPCore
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

    enum RelatedLoadState {
        case loading
        case loaded
        case empty
    }

    private enum JumpButtonMode: Equatable {
        case hidden
        case toInfo
        case toTop
    }

    enum PadLoadStage: Int {
        case stage1PrimaryPages = 1
        case stage2LeadRelated = 2
        case stage3FullViewport = 3
    }

    let artworkID: Int
    let initialCard: ArtworkCardItem
    var detail: ArtworkDetailPayload
    /// Fired when the primary visible artwork pages have settled so `ArtworkPagerViewController`
    /// can gently prefetch 1 neighbor only while the current page is idle.
    var onPrimaryMediaIdle: (() -> Void)?
    var isPrimaryMediaIdle: Bool = false
    private let onDismiss: () -> Void
    private let onDismissToHome: () -> Void
    private let onOpenRelated: (_ items: [ArtworkCardItem], _ index: Int, _ sourceView: @escaping (Int) -> UIView?) -> Void
    private let onBookmarkChanged: (Int, Bool) -> Void

    // Scroll containers (single-column on iPhone/compact, two-column gallery on iPad wide).
    // `DetailScrollView` yields downward pans at top-of-scroll so interactive pull-down dismiss
    // begins immediately without creating blank top bounce space.
    let phoneScrollView = DetailScrollView()
    private let phoneContentStack = UIStackView()

    private let padSplitStack = UIStackView()
    private let padLeftContainer = UIView()
    private let padAmbientGlowView = UIImageView()
    private let padAmbientMaskLayer = CAGradientLayer()
    let padLeftScroll = DetailScrollView()
    private let padDivider = UIView()
    private let padRightScroll = DetailScrollView()
    var isTwoColumnActive = false
    private var isPadVerticallyCentered = false
    private var hasAppliedInitialPadRightOffset = false
    var padLoadStage: PadLoadStage = .stage1PrimaryPages
    var padStageFallbackWorkItem: DispatchWorkItem?
    private var lastRelatedViewportY: CGFloat = -.greatestFiniteMagnitude
    private var activeMediaConstraints: [NSLayoutConstraint] = []
    private var activeDetailsConstraints: [NSLayoutConstraint] = []

    let mediaStack = UIStackView()
    private let detailsStack = UIStackView()

    // Liquid Glass info module card (Author + Title + Meta + Caption + Tags)
    private let infoGlassCard = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    let infoCardTintView = UIView()
    private let infoContentStack = UIStackView()

    // Per-page tracking for viewport-windowed progressive loading, dynamic aspect ratios, and eviction
    var renderedPages: [ArtworkDetailPayload.PageImage] = []
    var pageImageViews: [UIImageView] = []
    var pageContainers: [Int: UIView] = [:]
    var pageAspectConstraints: [Int: NSLayoutConstraint] = [:]
    var pageLoadingBars: [Int: NonLinearHorizontalProgressBar] = [:]
    var measuredPageRatios: [Int: CGFloat] = [:]
    var pageLoadedTiers: [Int: Int] = [:] // 0: none, 1: cardThumb, 2: lowerTier, 3: targetTier
    var pageLoadTokens: [Int: [UUID]] = [:]
    var pageFailedIndices: Set<Int> = []
    var pageRetryButtons: [Int: UIButton] = [:]
    var renderedPagesKey: String = ""
    var lastViewportWindowY: CGFloat = -.greatestFiniteMagnitude
    var wasInDetailsZone = false
    var isJumpingToDetails = false
    private var lastInfoCardShadowSize: CGSize = .zero

    weak var bottomEdgeReflectionView: UIImageView?
    var bottomEdgeVisibleHeightConstraint: NSLayoutConstraint?

    // Dynamic theme palette extracted from page 0
    var currentPalette: ArtworkDynamicPalette = .neutralDefault
    var didExtractPalette = false

    // Separated token pools so refreshing media pages NEVER cancels avatar or related thumbnails
    var mediaImageTokens: [UUID] = []
    private var avatarImageToken: UUID?

    var ugoiraPlayer: UgoiraFramePlayer?
    var loadedUgoiraFrames: [ArtworkDetailPayload.UgoiraFrame] = []
    var ugoiraFetchTask: Task<Void, Never>?
    var isFetchingUgoiraFrames = false
    var ugoiraPlaying = true
    weak var ugoiraPlayBadge: UIButton?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var bookmarkRequestGeneration: UInt64 = 0
    private var followRequestGeneration: UInt64 = 0

    // Author / Info / Tags / Related views
    let authorCard = UIView()
    private let authorAvatar = UIImageView()
    private let authorNameLabel = UILabel()
    private let followButton = UIButton(type: .system)
    let seriesBannerView = SeriesBannerView()
    private let titleHeaderRow = UIStackView()
    private let titleTextStack = UIStackView()
    private let titleLabel = UILabel()
    private let originalTitleLabel = UILabel()
    private let translationToggleButton = TranslationRevealAnimator.makeToggleButton(accessibilityLabel: "切换作品原文与译文")
    private let metaLabel = UILabel()
    let metadataBadgesView = MetadataBadgeWrapView()
    private let captionLabel = UILabel()
    let tagsContainer = TagWrapView()
    private var settingsObserver: NSObjectProtocol?

    // AI Translation state
    private var showingOriginalTranslation = false
    private var translatedTitle: String?
    private var translatedSeriesTitle: String?
    private var translatedCaption: String?
    private var aiTranslatedTags: [String: String] = [:]
    private var titleTranslationHandle: TranslationHandle?
    private var seriesTitleTranslationHandle: TranslationHandle?
    private var captionTranslationHandle: TranslationHandle?
    private var tagTranslationHandles: [TranslationHandle] = []
    private var translationStateObserver: NSObjectProtocol?
    private var lastTranslatedTitleSource = ""
    private var lastTranslatedSeriesTitleSource = ""
    private var lastTranslatedCaptionSource = ""
    private var lastTranslatedTagKey = ""

    private let relatedHeaderLabel = UILabel()
    private let relatedSlotContainer = UIView()
    private weak var activeRelatedSlotView: UIView?
    private let relatedSkeletonView = RelatedSkeletonGridView()
    private let relatedEmptyView = RelatedEmptyStateView()
    let relatedMasonryView = RelatedMasonryGridView()
    var relatedState: RelatedLoadState = .loading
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
    private var didCompleteDetailFetch = false
    private var commentCountIsLowerBound = false
    private var isMangaArtwork: Bool
    private var isNavigatingToTag = false
    private var padCommentsSheetTransition: PadBottomGlassSheetTransition?

    // 用户决策：首次打开大于 3 张图的作品时，淡入全屏暗化聚光灯引导高亮右上角下翻按钮，
    // 并在引导出现前短暂锁定顶部滚动防止手快下翻导致按钮变成回顶；点击「我知道了」或点下翻按钮后永久不再显示。
    private var multiPageJumpGuideView: MultiPageJumpCoachMarkView?
    private var scrollLockedForMultiPageGuide = false
    private var scrollUnlockSafetyWorkItem: DispatchWorkItem?
    var isViewCurrentlyVisible = false
    private var statsRecordedArtworkID: Int?
    private var pendingMultiPageGuideRecheckAfterModal = false

    /// Fired whenever the multi-page spotlight coach mark is shown (`true`) or dismissed/torn down (`false`),
    /// allowing `ArtworkPagerViewController` to lock/unlock horizontal artwork paging.
    var onMultiPageJumpGuideVisibilityChanged: ((Bool) -> Void)?

    var isShowingMultiPageJumpGuide: Bool {
        multiPageJumpGuideView != nil
    }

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
        self.isMangaArtwork = card.isManga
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
        scrollUnlockSafetyWorkItem?.cancel()
        ugoiraFetchTask?.cancel()
        if let player = ugoiraPlayer {
            Task { @MainActor in
                player.stopAndRelease()
            }
        }
        mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        pageLoadTokens.values.flatMap { $0 }.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        NativeArtworkImageLoader.shared.cancel(avatarImageToken)
        titleTranslationHandle?.cancel()
        seriesTitleTranslationHandle?.cancel()
        captionTranslationHandle?.cancel()
        tagTranslationHandles.forEach { $0.cancel() }
        if let observer = translationStateObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = settingsObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground

        // Pre-seed palette immediately if already cached for this artwork so frame 0 matches.
        if let cachedPalette = NativeArtworkImageLoader.shared.cachedArtworkPalette(cacheIdentifier: "\(artworkID)") {
            currentPalette = cachedPalette
            didExtractPalette = true
        }

        buildLayoutContainers()
        buildDetailsSection()
        buildFloatingTopBar()
        buildFloatingBottomBar()

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.updateResponsiveLayout(force: false)
            self.rebuildMoreMenu()
            self.rebuildBookmarkMenu()
            self.updateFollowAppearance()
            self.renderDetails()
        }

        registerLifecycleObservers()

        // Configure responsive layout FIRST so iPad enters two-column mode on frame 0
        // before rendering media pages (eliminates 1-2s initial layout/height delay).
        updateResponsiveLayout(force: true)
        renderMediaPages()
        renderDetails()
        applyDynamicPalette(animated: false)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyDynamicPalette(animated: false)
            self.updatePadAmbientGlowVisibility(animated: false)
        }

        if isTwoColumnActive {
            view.layoutIfNeeded()
            updatePadLeftVerticalAlignment()
            updatePadRightScrollInsets()
        }
        fetchFullDetail()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLandscapeTopSafeInsetIfNeeded()
        updatePadLeftVerticalAlignment()
        updatePadRightScrollInsets()
        updateJumpButtonState(animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateResponsiveLayout(force: false)
        applyLandscapeTopSafeInsetIfNeeded()
        updatePadLeftVerticalAlignment()
        updatePadRightScrollInsets()
        if padAmbientGlowView.bounds.size != padAmbientMaskLayer.bounds.size {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            padAmbientMaskLayer.frame = padAmbientGlowView.bounds
            CATransaction.commit()
        }
        updateJumpButtonState(animated: false)
        syncMultiPageJumpGuideLayout()
        if pendingMultiPageGuideRecheckAfterModal && !hasActiveModalPresentation {
            recheckMultiPageJumpGuideAfterModalDismissal()
        }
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
        return activeScroll.contentOffset.y <= -activeScroll.adjustedContentInset.top + 2.0
    }

    /// Checks whether the scroll view under `pointInView` is currently scrolled to the very top.
    func isScrolledToTop(at pointInView: CGPoint) -> Bool {
        let activeScroll: UIScrollView
        if isTwoColumnActive {
            let rightFrame = padRightScroll.convert(padRightScroll.bounds, to: view)
            let leftFrame = padLeftContainer.convert(padLeftContainer.bounds, to: view)
            if rightFrame.contains(pointInView) {
                activeScroll = padRightScroll
            } else if leftFrame.contains(pointInView) {
                activeScroll = padLeftScroll
            } else {
                activeScroll = pointInView.x >= leftFrame.maxX ? padRightScroll : padLeftScroll
            }
        } else {
            activeScroll = phoneScrollView
        }
        return activeScroll.contentOffset.y <= -activeScroll.adjustedContentInset.top + 2.0
    }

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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        lockTopScrollBeforeMultiPageGuideIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isViewCurrentlyVisible = false
        pendingMultiPageGuideRecheckAfterModal = false
        tearDownMultiPageJumpGuideWithoutMarkingSeen()
        pauseUgoiraForLifecycle()
        cancelTranslations()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent {
            padStageFallbackWorkItem?.cancel()
            padStageFallbackWorkItem = nil
            stopAndReleaseUgoira()
            mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
            mediaImageTokens.removeAll()
            pageLoadTokens.values.flatMap { $0 }.forEach { NativeArtworkImageLoader.shared.cancel($0) }
            pageLoadTokens.removeAll()
            NativeArtworkImageLoader.shared.cancel(avatarImageToken)
            avatarImageToken = nil
            pageImageViews.forEach { $0.image = nil }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isViewCurrentlyVisible = true
        pendingMultiPageGuideRecheckAfterModal = false
        isNavigatingToTag = false
        syncUgoiraPlaybackState()
        view.layoutIfNeeded()
        updateJumpButtonState(animated: false)
        presentMultiPageJumpGuideIfNeeded()
        checkRelatedFillAndPagination()
        triggerDetailTranslationsIfNeeded()
        recordBrowsingStatsIfVisible()
    }

    /// Records a local browsing statistic only after the user actually views this artwork on screen
    /// (preventing neighbor prefetch in `ArtworkPagerViewController` from inflating counts).
    private func recordBrowsingStatsIfVisible() {
        guard isViewCurrentlyVisible,
              PixAPRuntime.shared.settings.browsingStatsEnabled,
              statsRecordedArtworkID != artworkID else {
            return
        }
        let targetId = artworkID
        Task { @MainActor [weak self] in
            guard let self,
                  self.isViewCurrentlyVisible,
                  self.artworkID == targetId,
                  self.statsRecordedArtworkID != targetId,
                  PixAPRuntime.shared.settings.browsingStatsEnabled else {
                return
            }
            guard let cached = await PixAPRuntime.shared.api.cachedIllust(id: targetId) else {
                return
            }
            guard self.isViewCurrentlyVisible,
                  self.artworkID == targetId,
                  self.statsRecordedArtworkID != targetId else {
                return
            }
            self.statsRecordedArtworkID = targetId
            PixAPRuntime.shared.recordStatsArtworkView(illust: cached)
        }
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
                self?.recheckMultiPageJumpGuideAfterModalDismissal()
                self?.syncUgoiraPlaybackState()
            }
        }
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

        padLeftContainer.backgroundColor = .pixapGroupedBackground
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

    private func resolvedContainerSize() -> CGSize {
        if view.bounds.width > 10 && view.bounds.height > 10 { return view.bounds.size }
        if let winSize = view.window?.bounds.size, winSize.width > 10 && winSize.height > 10 { return winSize }
        if let sceneSize = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.screen.bounds.size, sceneSize.width > 10 && sceneSize.height > 10 {
            return sceneSize
        }
        return UIDevice.current.isPadOrMac ? CGSize(width: 1024, height: 1366) : CGSize(width: 390, height: 844)
    }

    // 用户决策：
    // - iPad 横屏（双栏）：相关推荐 3 列；
    // - iPad 竖屏双栏：相关推荐 2 列；
    // - iPad 竖屏单栏：相关推荐 3 列（窄分屏窗口 < 600pt 保持 2 列）；
    // - iPhone：始终 2 列。
    private func resolvedRelatedColumns(for size: CGSize, twoColumn: Bool) -> Int {
        guard UIDevice.current.isPadOrMac else { return 2 }
        let isLandscape = size.width > size.height
        if twoColumn {
            return isLandscape ? 3 : 2
        }
        return size.width >= 600 ? 3 : 2
    }

    private func updateResponsiveLayout(force: Bool) {
        let size = resolvedContainerSize()
        let isLandscape = size.width > size.height
        let settings = PixAPRuntime.shared.settings
        let shouldTwoColumn: Bool
        if UIDevice.current.isPadOrMac {
            // 用户决策：iPad 始终横屏双栏；竖屏状态由「竖屏状态作品布局」决定（默认双栏）。
            shouldTwoColumn = (isLandscape || settings.padPortraitTwoColumn) && size.width >= 680
        } else {
            // 用户决策：iPhone 竖屏始终单栏；开启「允许横屏浏览」后横屏为双栏。
            shouldTwoColumn = isLandscape && settings.allowPhoneLandscape
        }
        let targetCols = resolvedRelatedColumns(for: size, twoColumn: shouldTwoColumn)
        let changed = shouldTwoColumn != isTwoColumnActive
        if !force && !changed {
            if relatedMasonryView.columns != targetCols || relatedSkeletonView.columns != targetCols {
                relatedMasonryView.columns = targetCols
                relatedSkeletonView.columns = targetCols
                if !(detail.related ?? []).isEmpty {
                    renderRelatedArtworks()
                }
            }
            return
        }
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

        if shouldTwoColumn {
            phoneScrollView.isHidden = true
            padSplitStack.isHidden = false
            infoGlassCard.transform = .identity
            detailsStack.layer.zPosition = 0
            detailsStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 18, leading: 16, bottom: 112, trailing: 16)
            bottomEdgeReflectionView?.isHidden = true
            bottomEdgeVisibleHeightConstraint?.constant = 0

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
            hasAppliedInitialPadRightOffset = false
            updatePadLeftVerticalAlignment()
            updatePadRightScrollInsets()
        } else {
            hasAppliedInitialPadRightOffset = false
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

        relatedMasonryView.columns = targetCols
        relatedSkeletonView.columns = targetCols
        if changed && !(detail.related ?? []).isEmpty {
            renderRelatedArtworks()
        }
        updateJumpButtonState(animated: false)
    }

    func resolvedRatioForPage(at index: Int, page: ArtworkDetailPayload.PageImage) -> CGFloat {
        if let measured = measuredPageRatios[index] {
            return measured
        }
        let raw = CGFloat(max(page.height, 1)) / CGFloat(max(page.width, 1))
        return min(max(raw, 0.22), 5.0)
    }

    /// On iPad, if the total height of all artwork pages is strictly smaller than
    /// `padLeftScroll.bounds.height`, vertically center the artwork; otherwise align
    /// flush to the very top of the screen (`top = 0`) with zero gap.
    func updatePadLeftVerticalAlignment() {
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

    private func updatePadRightScrollInsets() {
        guard isTwoColumnActive else { return }
        let targetTop = view.safeAreaInsets.top + 56
        let targetBottom = max(100, view.safeAreaInsets.bottom + 84)
        let oldTop = padRightScroll.contentInset.top
        let oldBottom = padRightScroll.contentInset.bottom
        let insetChanged = abs(oldTop - targetTop) > 0.5 || abs(oldBottom - targetBottom) > 0.5

        guard insetChanged || !hasAppliedInitialPadRightOffset else { return }

        let isUserScrolling = padRightScroll.isDragging || padRightScroll.isDecelerating
        let wasAtTop = !isUserScrolling && padRightScroll.contentOffset.y <= -oldTop + 4
        let shouldResetToTop = !hasAppliedInitialPadRightOffset || wasAtTop

        if insetChanged {
            padRightScroll.contentInset = UIEdgeInsets(top: targetTop, left: 0, bottom: targetBottom, right: 0)
        }

        if shouldResetToTop && !isUserScrolling {
            if abs(padRightScroll.contentOffset.y - (-targetTop)) > 0.5 {
                padRightScroll.contentOffset = CGPoint(x: 0, y: -targetTop)
            }
            lastPadRightScrollY = -targetTop
        }

        if view.window != nil && padRightScroll.bounds.height > 10 {
            hasAppliedInitialPadRightOffset = true
        }
    }

    func updatePadAmbientGlow(from image: UIImage, animated: Bool) {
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
    func applyLandscapeTopSafeInsetIfNeeded() {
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

        configureTopCircleButton(backButton, symbol: "chevron.backward", label: l10n("back", fallback: "返回"))
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        let longBack = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressBack(_:)))
        backButton.addGestureRecognizer(longBack)

        configureTopCircleButton(jumpButton, symbol: "chevron.down", label: l10n("artwork_info", fallback: "作品简介"))
        jumpButton.addTarget(self, action: #selector(handleQuickJumpTap), for: .touchUpInside)
        jumpButton.alpha = 0
        jumpButton.isHidden = true

        configureTopCircleButton(moreButton, symbol: "ellipsis", label: l10n("more", fallback: "更多"))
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
    func updateJumpButtonState(animated: Bool) {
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
            let label = nextMode == .toInfo
                ? l10n("artwork_info", fallback: "作品简介")
                : l10n("back_to_top", fallback: "返回顶部")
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
        performQuickJump(emitHaptic: true)
    }

    private func performQuickJump(emitHaptic: Bool) {
        guard !isTwoColumnActive else { return }
        if multiPageJumpGuideView != nil {
            dismissMultiPageJumpGuide(markSeen: true, triggerJump: false)
        }
        if emitHaptic {
            PixAPHaptics.selection()
        }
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

    // MARK: - Multi-Page (>3 Pages) Quick-Jump Spotlight Guide

    private var effectivePageCount: Int {
        max(detail.pages.count, detail.expectedPageCount ?? 1, initialCard.pageCount)
    }

    private var isEligibleForMultiPageJumpGuide: Bool {
        !PixAPRuntime.shared.settings.didShowMultiPageJumpGuide
            && !isTwoColumnActive
            && effectivePageCount > 3
    }

    private func setScrollLockedForMultiPageGuide(_ locked: Bool) {
        guard scrollLockedForMultiPageGuide != locked else { return }
        scrollLockedForMultiPageGuide = locked
        phoneScrollView.isScrollEnabled = !locked
        if !locked {
            scrollUnlockSafetyWorkItem?.cancel()
            scrollUnlockSafetyWorkItem = nil
        }
    }

    var hasActiveModalPresentation: Bool {
        presentedViewController != nil
            || parent?.presentedViewController != nil
            || parent?.parent?.presentedViewController != nil
            || navigationController?.presentedViewController != nil
    }

    /// Prevents a fast user from scrolling away from the top of a >3-page artwork before the
    /// one-time spotlight guide appears (which would flip the top-right jump button into "to top").
    private func lockTopScrollBeforeMultiPageGuideIfNeeded() {
        guard isEligibleForMultiPageJumpGuide,
              multiPageJumpGuideView == nil,
              !hasActiveModalPresentation else {
            releaseScrollLockIfMultiPageGuideUnavailable()
            return
        }
        let atTop = phoneScrollView.contentOffset.y <= -phoneScrollView.contentInset.top + 8
        guard atTop else { return }
        setScrollLockedForMultiPageGuide(true)

        // Safety valve: never keep scrolling locked indefinitely if full detail fetch stalls offline.
        scrollUnlockSafetyWorkItem?.cancel()
        let safety = DispatchWorkItem { [weak self] in
            guard let self, self.multiPageJumpGuideView == nil else { return }
            self.setScrollLockedForMultiPageGuide(false)
        }
        scrollUnlockSafetyWorkItem = safety
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: safety)
    }

    private func releaseScrollLockIfMultiPageGuideUnavailable() {
        if multiPageJumpGuideView == nil {
            setScrollLockedForMultiPageGuide(false)
        }
    }

    private func recheckMultiPageJumpGuideAfterModalDismissal() {
        guard pendingMultiPageGuideRecheckAfterModal,
              !hasActiveModalPresentation,
              isViewCurrentlyVisible else { return }
        pendingMultiPageGuideRecheckAfterModal = false
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  !self.hasActiveModalPresentation,
                  self.isViewCurrentlyVisible else { return }
            self.view.layoutIfNeeded()
            self.updateJumpButtonState(animated: false)
            self.presentMultiPageJumpGuideIfNeeded()
        }
    }

    private func spotlightCenterInView() -> CGPoint {
        jumpButton.convert(CGPoint(x: jumpButton.bounds.midX, y: jumpButton.bounds.midY), to: view)
    }

    private func presentMultiPageJumpGuideIfNeeded() {
        guard isViewCurrentlyVisible,
              multiPageJumpGuideView == nil,
              view.window != nil else { return }

        // Never mount the spotlight coach mark behind an active sheet/overFullScreen/alert modal.
        guard !hasActiveModalPresentation else {
            pendingMultiPageGuideRecheckAfterModal = true
            releaseScrollLockIfMultiPageGuideUnavailable()
            if let modal = presentedViewController
                ?? parent?.presentedViewController
                ?? parent?.parent?.presentedViewController
                ?? navigationController?.presentedViewController,
               modal.isBeingDismissed,
               let tc = modal.transitionCoordinator {
                tc.animate(alongsideTransition: nil) { [weak self] _ in
                    self?.recheckMultiPageJumpGuideAfterModalDismissal()
                }
            }
            return
        }

        guard isEligibleForMultiPageJumpGuide else {
            releaseScrollLockIfMultiPageGuideUnavailable()
            return
        }

        // Wait briefly for `fetchFullDetail()` if initial placeholder had only 1 short page.
        guard jumpButtonMode == .toInfo, !jumpButton.isHidden, jumpButton.bounds.width > 1 else {
            if didCompleteDetailFetch {
                releaseScrollLockIfMultiPageGuideUnavailable()
            }
            return
        }

        // Cancel safety timer once the guide itself is presented and dismissible by the user.
        pendingMultiPageGuideRecheckAfterModal = false
        scrollUnlockSafetyWorkItem?.cancel()
        scrollUnlockSafetyWorkItem = nil
        setScrollLockedForMultiPageGuide(true)

        let guide = MultiPageJumpCoachMarkView(
            title: l10n("multi_page_jump_guide_title", fallback: "直达作品简介"),
            message: l10n(
                "multi_page_jump_guide_message",
                fallback: "多图作品在顶部时，点击右上角下翻按钮即可一键直达作品简介与相关推荐。"
            ),
            acknowledgeTitle: l10n("got_it", fallback: "我知道了"),
            spotlightLabel: l10n("artwork_info", fallback: "作品简介")
        )
        guide.frame = view.bounds
        guide.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        guide.updateSpotlight(center: spotlightCenterInView())
        guide.onAcknowledge = { [weak self] in
            self?.dismissMultiPageJumpGuide(markSeen: true, triggerJump: false)
        }
        guide.onTapSpotlight = { [weak self] in
            self?.dismissMultiPageJumpGuide(markSeen: true, triggerJump: true)
        }
        view.addSubview(guide)
        view.bringSubviewToFront(guide)
        multiPageJumpGuideView = guide
        onMultiPageJumpGuideVisibilityChanged?(true)
        guide.presentAnimated()
    }

    private func syncMultiPageJumpGuideLayout() {
        guard let guide = multiPageJumpGuideView else { return }
        if isTwoColumnActive || jumpButtonMode != .toInfo || jumpButton.isHidden {
            dismissMultiPageJumpGuide(markSeen: false, triggerJump: false)
            return
        }
        guide.updateSpotlight(center: spotlightCenterInView())
    }

    private func dismissMultiPageJumpGuide(markSeen: Bool, triggerJump: Bool) {
        if markSeen {
            PixAPRuntime.shared.settings.didShowMultiPageJumpGuide = true
        }
        let wasShowing = multiPageJumpGuideView != nil
        let guide = multiPageJumpGuideView
        multiPageJumpGuideView = nil
        setScrollLockedForMultiPageGuide(false)
        if wasShowing {
            onMultiPageJumpGuideVisibilityChanged?(false)
        }
        guide?.dismissAnimated {}
        if triggerJump {
            performQuickJump(emitHaptic: false)
        }
    }

    private func tearDownMultiPageJumpGuideWithoutMarkingSeen() {
        scrollUnlockSafetyWorkItem?.cancel()
        scrollUnlockSafetyWorkItem = nil
        let wasShowing = multiPageJumpGuideView != nil
        if let guide = multiPageJumpGuideView {
            multiPageJumpGuideView = nil
            guide.removeFromSuperview()
        }
        setScrollLockedForMultiPageGuide(false)
        if wasShowing {
            onMultiPageJumpGuideVisibilityChanged?(false)
        }
    }

    private func rebuildMoreMenu() {
        let saveAll = UIAction(
            title: l10n("save_all_pages", fallback: "保存全部原图"),
            image: UIImage(systemName: "square.and.arrow.down.on.square")
        ) { [weak self] _ in
            self?.performSaveAllPages()
        }
        let copyImage = UIAction(
            title: l10n("copy_original_image", fallback: "复制原图"),
            image: UIImage(systemName: "photo.on.rectangle")
        ) { [weak self] _ in
            guard let self else { return }
            self.copyPageImageToPasteboard(pageIndex: self.currentVisibleMediaPageIndex())
        }
        let copyLink = UIAction(
            title: l10n("copy_artwork_link", fallback: "复制作品链接"),
            image: UIImage(systemName: "link")
        ) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = "https://www.pixiv.net/artworks/\(self.artworkID)"
            NativeHUD.showSuccess(self.l10n("link_copied", fallback: "已复制链接"))
        }
        let copyInfo = UIAction(
            title: l10n("copy_artwork_info", fallback: "复制作品信息"),
            image: UIImage(systemName: "doc.on.doc")
        ) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = "\(self.detail.title) - \(self.detail.authorName) (https://www.pixiv.net/artworks/\(self.artworkID))"
            NativeHUD.showSuccess(self.l10n("info_copied", fallback: "已复制作品信息"))
        }
        let shareAction = UIAction(
            title: l10n("share", fallback: "分享"),
            image: UIImage(systemName: "square.and.arrow.up")
        ) { [weak self] _ in
            guard let self else { return }
            self.presentShareSheet(from: self.moreButton, pageIndex: self.currentVisibleMediaPageIndex())
        }

        let muteWork = UIAction(
            title: l10n("mute_work", fallback: "屏蔽作品"),
            image: UIImage(systemName: "eye.slash"),
            attributes: .destructive
        ) { [weak self] _ in
            guard let self else { return }
            let id = self.artworkID
            Task {
                await NativeCoreService.shared.muteWork(id: id)
            }
            self.onDismiss()
        }
        let muteAuthor = UIAction(
            title: l10n("mute_author", fallback: "屏蔽画师"),
            image: UIImage(systemName: "person.crop.circle.badge.xmark"),
            attributes: .destructive
        ) { [weak self] _ in
            guard let self else { return }
            let authorId = self.detail.authorId
            Task {
                await NativeCoreService.shared.muteAuthor(id: authorId)
            }
            self.onDismiss()
        }
        let dangerMenu = UIMenu(options: .displayInline, children: [muteWork, muteAuthor])
        moreButton.menu = UIMenu(title: "", children: [saveAll, copyImage, copyInfo, shareAction, copyLink, dangerMenu])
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

        configureBottomButton(bookmarkButton, symbol: "heart", label: l10n("bookmark", fallback: "收藏"), action: #selector(handleBookmarkTap))
        bookmarkButton.showsMenuAsPrimaryAction = false
        rebuildBookmarkMenu()

        configureBottomButton(saveButton, symbol: "arrow.down.circle", label: l10n("save_original_image", fallback: "保存原图"), action: #selector(handleSaveTap))
        let longSave = UILongPressGestureRecognizer(target: self, action: #selector(handleSaveLongPress(_:)))
        saveButton.addGestureRecognizer(longSave)

        commentBarButton.translatesAutoresizingMaskIntoConstraints = false
        commentBarButton.accessibilityLabel = l10n("comments", fallback: "评论")
        commentBarButton.addTarget(self, action: #selector(handleOpenComments), for: .touchUpInside)

        configureBottomButton(shareButton, symbol: "square.and.arrow.up", label: l10n("share", fallback: "分享"), action: #selector(handleShareTap))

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

        seriesBannerView.isHidden = true
        seriesBannerView.onTap = { [weak self] in
            guard let self,
                  let sid = self.detail.seriesId, sid > 0,
                  let stitle = self.detail.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !stitle.isEmpty else { return }
            self.openSeriesDetail(seriesId: sid, title: stitle)
        }

        metaLabel.font = .preferredFont(forTextStyle: .caption1)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 0

        metadataBadgesView.isHidden = true

        captionLabel.font = .preferredFont(forTextStyle: .body)
        captionLabel.textColor = .label
        captionLabel.numberOfLines = 0

        tagsContainer.onSelectTag = { [weak self] tag in
            guard let self, !self.isNavigatingToTag, !self.isBeingDismissed else { return }
            self.isNavigatingToTag = true
            let presenter = self.presentingViewController
            if let presenter {
                presenter.dismiss(animated: true) {
                    // Defer one runloop turn so UIKit's `.zoom` dismissal fully settles
                    // before presenting the Search Results modal stack.
                    DispatchQueue.main.async {
                        NativeCoreService.shared.openTag(tag)
                    }
                }
            } else {
                self.isNavigatingToTag = false
                NativeCoreService.shared.openTag(tag)
            }
        }

        [authorCard, seriesBannerView, titleHeaderRow, metaLabel, metadataBadgesView, captionLabel, tagsContainer]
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

        relatedHeaderLabel.text = l10n("related_artworks", fallback: "相关作品")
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

        applyCurrentSeriesPresentation()

        let viewsLabel = l10n("meta_views", fallback: "浏览")
        let bookmarksLabel = l10n("bookmark", fallback: "收藏")
        var parts: [String] = ["ID \(detail.id)", "\(detail.width) × \(detail.height)"]
        if detail.totalView > 0 { parts.append("\(viewsLabel) \(detail.totalView)") }
        if detail.totalBookmarks > 0 { parts.append("\(bookmarksLabel) \(detail.totalBookmarks)") }
        if !detail.createDate.isEmpty { parts.append(detail.createDate) }
        metaLabel.text = parts.joined(separator: "  ·  ")

        let cleanTools = (detail.tools ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let hasBadges = detail.isAI || !cleanTools.isEmpty
        metadataBadgesView.isHidden = !hasBadges
        if hasBadges {
            metadataBadgesView.configure(
                isAI: detail.isAI,
                tools: cleanTools,
                palette: currentPalette,
                traitCollection: traitCollection
            )
        }

        relatedHeaderLabel.text = l10n("related_artworks", fallback: "相关作品")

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
            commentBarButton.setCount(total, isLowerBound: commentCountIsLowerBound)
        }

        NativeArtworkImageLoader.shared.cancel(avatarImageToken)
        avatarImageToken = nil
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(
            path: detail.authorAvatarPath,
            url: detail.authorAvatarUrl,
            maxPixelDimension: 256
        ) {
            authorAvatar.setArtworkImage(cachedAvatar, animated: false)
        } else if let token = NativeArtworkImageLoader.shared.loadImage(
            path: detail.authorAvatarPath,
            url: detail.authorAvatarUrl,
            maxPixelDimension: 256,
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
        let cols = resolvedRelatedColumns(for: resolvedContainerSize(), twoColumn: isTwoColumnActive)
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

    func updateVisibleRelatedCards(force: Bool) {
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
        let id = artworkID
        let isAI = detail.isAI
        Task { @MainActor [weak self] in
            let page = await NativeCoreService.shared.fetchRelatedArtworks(id: id, nextUrl: next, isAI: isAI)
            guard let self else { return }
            self.isLoadingMoreRelated = false
            self.relatedNextUrl = page.nextUrl
            let incoming = page.items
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

    func updateFollowAppearance() {
        var cfg: UIButton.Configuration
        if detail.isFollowed {
            cfg = UIButton.Configuration.plain()
            cfg.background.backgroundColor = currentPalette.tagBackground
            cfg.background.strokeColor = currentPalette.tagBorder
            cfg.background.strokeWidth = 0.5
            cfg.baseForegroundColor = currentPalette.tagForeground
            cfg.title = l10n("followed", fallback: "已关注")
        } else {
            cfg = UIButton.Configuration.filled()
            cfg.baseBackgroundColor = currentPalette.followAccentBackground
            cfg.baseForegroundColor = currentPalette.followAccentForeground
            cfg.title = l10n("follow", fallback: "关注")
        }
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 15, bottom: 6, trailing: 15)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        followButton.configuration = cfg

        let isFollowed = detail.isFollowed
        let publicAction = UIAction(
            title: isFollowed
                ? l10n("unfollow", fallback: "取消关注")
                : l10n("public_follow", fallback: "公开关注"),
            image: UIImage(systemName: isFollowed ? "person.badge.minus" : "person.badge.plus"),
            attributes: isFollowed ? .destructive : []
        ) { [weak self] _ in
            self?.setFollow(!isFollowed, isPrivate: false)
        }
        let privateAction = UIAction(
            title: l10n("private_follow", fallback: "悄悄关注"),
            image: UIImage(systemName: "lock")
        ) { [weak self] _ in
            self?.setFollow(true, isPrivate: true)
        }
        followButton.menu = UIMenu(title: "", children: [publicAction, privateAction])
        followButton.showsMenuAsPrimaryAction = false
    }

    private func updateBookmarkAppearance() {
        var cfg = bookmarkButton.configuration
        cfg?.image = UIImage(
            systemName: detail.isBookmarked ? "heart.fill" : "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        )
        cfg?.baseForegroundColor = detail.isBookmarked ? .systemPink : .label
        bookmarkButton.configuration = cfg
        rebuildBookmarkMenu()
    }

    private func rebuildBookmarkMenu() {
        let wasBookmarked = detail.isBookmarked
        let editTags = UIAction(
            title: l10n("edit_bookmark_tags", fallback: "编辑收藏与标签"),
            image: UIImage(systemName: "tag")
        ) { [weak self] _ in
            self?.presentBookmarkTagEditor()
        }
        let publicBookmark = UIAction(
            title: wasBookmarked
                ? l10n("remove_bookmark", fallback: "取消收藏")
                : l10n("public_bookmark", fallback: "公开收藏"),
            image: UIImage(systemName: wasBookmarked ? "heart.slash" : "heart"),
            attributes: wasBookmarked ? .destructive : []
        ) { [weak self] _ in
            // Explicit public bookmark passes `isPrivate: false` so `defaultPrivateLike` never overrides it.
            self?.setBookmarked(!wasBookmarked, isPrivate: false)
        }
        let privateBookmark = UIAction(
            title: l10n("private_bookmark", fallback: "私密收藏"),
            image: UIImage(systemName: "lock")
        ) { [weak self] _ in
            self?.setBookmarked(true, isPrivate: true)
        }
        bookmarkButton.menu = UIMenu(title: "", children: [editTags, publicBookmark, privateBookmark])
    }

    // MARK: - Instant Non-Blocking Core Fetch

    private func fetchFullDetail() {
        guard !didFetchDetail else { return }
        didFetchDetail = true

        let id = artworkID
        let initialIsAI = initialCard.isAI

        if initialCard.isUgoira {
            fetchUgoiraFramesAsyncIfNeeded()
        }

        Task { @MainActor [weak self] in
            if let cached = await PixAPRuntime.shared.api.cachedIllust(id: id) {
                self?.isMangaArtwork = cached.isManga
            }
            // Non-blocking metadata fetch: never wait on Ugoira ZIP download before showing cover & metadata.
            let fetched = await NativeCoreService.shared.fetchArtworkDetail(
                id: id,
                recordHistory: true,
                includeUgoiraFrames: false
            )
            guard let self else { return }
            self.didCompleteDetailFetch = true
            guard var decoded = fetched else {
                self.releaseScrollLockIfMultiPageGuideUnavailable()
                return
            }
            if let cached = await PixAPRuntime.shared.api.cachedIllust(id: id) {
                self.isMangaArtwork = cached.isManga
            }
            if decoded.related == nil {
                decoded.related = self.detail.related
            }
            let detailHasExactCommentCount = decoded.totalComments != nil
            if decoded.totalComments == nil {
                decoded.totalComments = self.detail.totalComments
            } else {
                self.commentCountIsLowerBound = false
            }
            let pagesChanged = decoded.pages != self.detail.pages || decoded.isUgoira != self.detail.isUgoira
            self.detail = decoded
            self.applyLandscapeTopSafeInsetIfNeeded()
            if pagesChanged {
                self.renderMediaPages()
            }
            if decoded.isUgoira {
                self.fetchUgoiraFramesAsyncIfNeeded()
            }
            self.renderDetails()
            self.recordBrowsingStatsIfVisible()
            self.view.layoutIfNeeded()
            self.updateJumpButtonState(animated: false)
            self.presentMultiPageJumpGuideIfNeeded()

            // Only query comment count when `/v1/illust/detail` (or cache) did not already
            // supply an exact `total_comments`, so `/v3/illust/comments`'s 30-item page size
            // never overwrites a real comment count.
            if !detailHasExactCommentCount {
                if let result = await NativeCoreService.shared.fetchCommentCount(illustId: id) {
                    let hasExactAlready = self.detail.totalComments != nil && !self.commentCountIsLowerBound
                    if !(hasExactAlready && result.isLowerBound) {
                        self.detail.totalComments = result.count
                        self.commentCountIsLowerBound = result.isLowerBound
                        self.commentBarButton.setCount(result.count, isLowerBound: result.isLowerBound)
                    }
                }
            }
        }

        relatedState = .loading
        renderRelatedArtworks()

        Task { @MainActor [weak self] in
            let page = await NativeCoreService.shared.fetchRelatedArtworks(id: id, nextUrl: nil, isAI: initialIsAI)
            if !page.items.isEmpty {
                guard let self else { return }
                self.relatedNextUrl = page.nextUrl
                self.detail.related = page.items
                self.relatedState = .loaded
                self.renderRelatedArtworks()
                DispatchQueue.main.async { [weak self] in
                    self?.checkRelatedFillAndPagination()
                }
                return
            }

            // Retry once after 0.6s in case of transient connection contention; if still empty,
            // confirm empty state and display the subtle `———— 暂无 ————` indicator.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let isAI = self.flatMap({ ($0.detail.related ?? []).isEmpty ? $0.detail.isAI : nil }) else {
                return
            }
            let retryPage = await NativeCoreService.shared.fetchRelatedArtworks(id: id, nextUrl: nil, isAI: isAI)
            guard let self else { return }
            self.relatedNextUrl = retryPage.nextUrl
            self.detail.related = retryPage.items
            self.relatedState = retryPage.items.isEmpty ? .empty : .loaded
            self.renderRelatedArtworks()
            if !retryPage.items.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    self?.checkRelatedFillAndPagination()
                }
            }
        }
    }

    // MARK: - User Actions

    @objc private func handleBack() {
        onDismiss()
    }

    @objc private func handleLongPressBack(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        PixAPHaptics.impact(.medium)
        onDismissToHome()
    }

    @objc private func handleBookmarkTap() {
        toggleBookmark(forcePrivate: nil)
    }

    func triggerToggleBookmarkFromKeyboard() {
        toggleBookmark(forcePrivate: nil)
    }

    func triggerSaveFromKeyboard() {
        handleSaveTap()
    }

    private func presentBookmarkTagEditor() {
        PixAPHaptics.impact(.light)
        BookmarkTagEditorController.present(
            from: self,
            illustId: artworkID,
            initialTags: detail.tags.map(\.name),
            initiallyBookmarked: detail.isBookmarked
        ) { [weak self] bookmarked in
            guard let self else { return }
            self.detail.isBookmarked = bookmarked
            self.updateBookmarkAppearance()
            self.onBookmarkChanged(self.artworkID, bookmarked)
        }
    }

    private func animateBookmarkBounce() {
        UIView.animate(springDuration: 0.32, bounce: 0.25) {
            self.bookmarkButton.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
        } completion: { _ in
            UIView.animate(springDuration: 0.28, bounce: 0.2) {
                self.bookmarkButton.transform = .identity
            }
        }
    }

    private func setBookmarked(_ bookmarked: Bool, isPrivate: Bool) {
        let previous = detail.isBookmarked
        bookmarkRequestGeneration &+= 1
        let gen = bookmarkRequestGeneration
        detail.isBookmarked = bookmarked
        updateBookmarkAppearance()
        onBookmarkChanged(artworkID, bookmarked)
        PixAPHaptics.notification(.success)
        animateBookmarkBounce()
        let id = artworkID
        Task { @MainActor [weak self] in
            let ok = await NativeCoreService.shared.setArtworkBookmarked(
                id: id,
                bookmarked: bookmarked,
                isPrivate: isPrivate
            )
            guard let self, self.bookmarkRequestGeneration == gen else { return }
            if !ok {
                self.detail.isBookmarked = previous
                self.updateBookmarkAppearance()
                self.onBookmarkChanged(self.artworkID, previous)
                PixAPHaptics.notification(.error)
                NativeHUD.showError(self.l10n("failed", fallback: "失败"))
            }
        }
    }

    @discardableResult
    private func toggleBookmark(
        forcePrivate: Bool? = nil,
        onResult: ((Bool) -> Void)? = nil
    ) -> Bool {
        let previous = detail.isBookmarked
        let optimistic = !previous
        bookmarkRequestGeneration &+= 1
        let gen = bookmarkRequestGeneration
        detail.isBookmarked = optimistic
        updateBookmarkAppearance()
        onBookmarkChanged(artworkID, optimistic)
        PixAPHaptics.notification(.success)
        animateBookmarkBounce()
        let id = artworkID
        Task { @MainActor [weak self] in
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id,
                currentlyBookmarked: previous,
                forcePrivate: forcePrivate
            )
            guard let self, self.bookmarkRequestGeneration == gen else { return }
            if let confirmed {
                if self.detail.isBookmarked != confirmed {
                    self.detail.isBookmarked = confirmed
                    self.updateBookmarkAppearance()
                    self.onBookmarkChanged(self.artworkID, confirmed)
                }
                onResult?(confirmed)
            } else {
                self.detail.isBookmarked = previous
                self.updateBookmarkAppearance()
                self.onBookmarkChanged(self.artworkID, previous)
                onResult?(previous)
                PixAPHaptics.notification(.error)
                NativeHUD.showError(self.l10n("failed", fallback: "失败"))
            }
        }
        return optimistic
    }

    private func currentVisibleMediaPageIndex() -> Int {
        guard !renderedPages.isEmpty else { return 0 }
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let viewportTop = activeScroll.contentOffset.y
        let viewportCenterY = viewportTop + max(activeScroll.bounds.height, 200) * 0.45
        var bestIndex = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for idx in 0..<renderedPages.count {
            guard let container = pageContainers[idx] else { continue }
            let host = (idx == renderedPages.count - 1) ? (container.superview ?? container) : container
            let frame = host.frame
            guard frame.height > 1 else { continue }
            if viewportCenterY >= frame.minY && viewportCenterY <= frame.maxY {
                return idx
            }
            let dist = abs(frame.midY - viewportCenterY)
            if dist < bestDistance {
                bestDistance = dist
                bestIndex = idx
            }
        }
        return min(max(0, bestIndex), max(0, detail.pages.count - 1))
    }

    private func performSave(pageIndex: Int) {
        let id = artworkID
        let safePage = min(max(0, pageIndex), max(0, detail.pages.count - 1))
        if detail.isUgoira {
            Task {
                _ = await NativeCoreService.shared.exportUgoiraGIF(id: id)
            }
        } else {
            Task {
                await NativeCoreService.shared.saveArtwork(id: id, page: safePage)
            }
        }
    }

    private func performSaveAllPages() {
        let id = artworkID
        if detail.isUgoira {
            Task {
                _ = await NativeCoreService.shared.exportUgoiraGIF(id: id)
            }
        } else {
            Task {
                await NativeCoreService.shared.saveAllPages(id: id)
            }
        }
    }

    private func presentSaveConfirmationAlert(pageIndex: Int, offerAllPages: Bool) {
        let pageCount = max(1, detail.pages.count)
        let safePage = min(max(0, pageIndex), pageCount - 1)
        let title = l10n("save_original_image", fallback: "保存原图")
        let message: String
        if detail.isUgoira {
            message = l10n("confirm_save_ugoira_message", fallback: "确认导出并保存此动图 GIF？")
        } else if pageCount > 1 {
            message = "\(l10n("confirm_save_page_message", fallback: "确认保存原图？")) (\(safePage + 1) / \(pageCount))"
        } else {
            message = l10n("confirm_save_artwork_message", fallback: "确认保存此作品原图？")
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        let primaryTitle = (pageCount > 1 && !detail.isUgoira)
            ? l10n("save_current_page", fallback: "保存当前页")
            : l10n("save", fallback: "保存")
        alert.addAction(UIAlertAction(title: primaryTitle, style: .default) { [weak self] _ in
            self?.performSave(pageIndex: safePage)
        })
        if offerAllPages && pageCount > 1 && !detail.isUgoira {
            alert.addAction(UIAlertAction(title: l10n("save_all_pages", fallback: "保存全部原图"), style: .default) { [weak self] _ in
                self?.performSaveAllPages()
            })
        }
        alert.addAction(UIAlertAction(title: l10n("cancel", fallback: "取消"), style: .cancel))
        present(alert, animated: true)
    }

    @objc func handleMediaPageLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let container = gesture.view else { return }
        let pageIndex = container.tag
        PixAPHaptics.impact(.medium)
        if PixAPRuntime.shared.settings.longPressSaveConfirm {
            presentSaveConfirmationAlert(pageIndex: pageIndex, offerAllPages: detail.pages.count > 1 && !detail.isUgoira)
        } else {
            performSave(pageIndex: pageIndex)
        }
    }

    @objc private func handleSaveTap() {
        let settings = PixAPRuntime.shared.settings
        let currentPage = currentVisibleMediaPageIndex()
        let isMultiPage = detail.pages.count > 1 && !detail.isUgoira

        if settings.illustDetailSaveSkipLongPress || !isMultiPage {
            PixAPHaptics.impact(.medium)
            performSave(pageIndex: currentPage)
            return
        }

        PixAPHaptics.selection()
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        let currentPageTitle = "\(l10n("save_current_page", fallback: "保存当前页")) (\(currentPage + 1) / \(detail.pages.count))"
        sheet.addAction(UIAlertAction(title: currentPageTitle, style: .default) { [weak self] _ in
            PixAPHaptics.impact(.medium)
            self?.performSave(pageIndex: currentPage)
        })
        sheet.addAction(UIAlertAction(title: l10n("save_all_pages", fallback: "保存全部原图"), style: .default) { [weak self] _ in
            PixAPHaptics.impact(.medium)
            self?.performSaveAllPages()
        })
        sheet.addAction(UIAlertAction(title: l10n("cancel", fallback: "取消"), style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = saveButton
            pop.sourceRect = saveButton.bounds
        }
        present(sheet, animated: true)
    }

    @objc private func handleSaveLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        PixAPHaptics.impact(.medium)
        let currentPage = currentVisibleMediaPageIndex()
        let isMultiPage = detail.pages.count > 1 && !detail.isUgoira

        if PixAPRuntime.shared.settings.longPressSaveConfirm {
            presentSaveConfirmationAlert(pageIndex: currentPage, offerAllPages: isMultiPage)
        } else if isMultiPage {
            performSaveAllPages()
        } else {
            performSave(pageIndex: currentPage)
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
        seriesTitleTranslationHandle?.cancel()
        seriesTitleTranslationHandle = nil
        captionTranslationHandle?.cancel()
        captionTranslationHandle = nil
        tagTranslationHandles.forEach { $0.cancel() }
        tagTranslationHandles.removeAll()
        // Allow `viewDidAppear` -> `triggerDetailTranslationsIfNeeded()` to retry any field
        // whose translation was still in flight when the view disappeared.
        if translatedTitle == nil {
            lastTranslatedTitleSource = ""
        }
        if translatedSeriesTitle == nil {
            lastTranslatedSeriesTitleSource = ""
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
        lastTranslatedSeriesTitleSource = ""
        lastTranslatedCaptionSource = ""
        lastTranslatedTagKey = ""
        if !TranslationService.shared.canTranslate {
            cancelTranslations()
            translatedTitle = nil
            translatedSeriesTitle = nil
            translatedCaption = nil
            aiTranslatedTags.removeAll()
            showingOriginalTranslation = false
        }
        renderDetails()
    }

    @objc private func handleToggleTranslation() {
        showingOriginalTranslation.toggle()
        TranslationRevealAnimator.updateToggleButton(translationToggleButton, showingOriginal: showingOriginalTranslation)
        applyCurrentSeriesPresentation()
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
            || (translatedSeriesTitle != nil)
            || (translatedCaption != nil)
            || !aiTranslatedTags.isEmpty
            || detail.tags.contains { !($0.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
        let shouldShow = TranslationService.shared.isFeatureAvailable
            && (TranslationService.shared.canTranslate || hasAnyTranslatedContent)
            && hasAnyTranslatedContent
        translationToggleButton.isHidden = !shouldShow
        TranslationRevealAnimator.updateToggleButton(translationToggleButton, showingOriginal: showingOriginalTranslation)
    }

    private func applyCurrentSeriesPresentation() {
        guard let sid = detail.seriesId, sid > 0,
              let rawSeries = detail.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawSeries.isEmpty else {
            seriesBannerView.isHidden = true
            return
        }
        let displayTitle: String
        if !showingOriginalTranslation,
           TranslationService.shared.isFeatureAvailable,
           let translated = translatedSeriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !translated.isEmpty {
            displayTitle = translated
        } else {
            displayTitle = rawSeries
        }
        seriesBannerView.configure(title: displayTitle, palette: currentPalette, traitCollection: traitCollection)
        seriesBannerView.isHidden = false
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

        // 1b) Manga / Illustration Series Title (High priority)
        let rawSeriesTitle = detail.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let sid = detail.seriesId, sid > 0, !rawSeriesTitle.isEmpty, rawSeriesTitle != lastTranslatedSeriesTitleSource {
            lastTranslatedSeriesTitleSource = rawSeriesTitle
            seriesTitleTranslationHandle?.cancel()
            seriesTitleTranslationHandle = TranslationService.shared.translate(
                text: rawSeriesTitle,
                priority: .high,
                context: context
            ) { [weak self] result in
                guard let self,
                      self.detail.seriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines) == rawSeriesTitle else {
                    return
                }
                if case .translated(let translated, _) = result, !translated.isEmpty, translated != rawSeriesTitle {
                    self.translatedSeriesTitle = translated
                    self.updateTranslationToggleVisibility()
                    if !self.showingOriginalTranslation {
                        self.applyCurrentSeriesPresentation()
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

    private func openSeriesDetail(seriesId: Int, title: String) {
        let seriesVC = NativeSeriesDetailViewController(
            seriesId: seriesId,
            initialTitle: title
        )
        let nav = UINavigationController(rootViewController: seriesVC)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    private func loadImageAsync(path: String?, url: String?) async -> UIImage? {
        if let cached = NativeArtworkImageLoader.shared.cachedOrLocalImage(path: path, url: url) {
            return cached
        }
        guard (path?.isEmpty == false) || (url?.isEmpty == false) else { return nil }
        return await withCheckedContinuation { continuation in
            NativeArtworkImageLoader.shared.loadImage(path: path, url: url, priority: true) { image in
                continuation.resume(returning: image)
            }
        }
    }

    private func resolvePageImage(at pageIndex: Int, preferOriginal: Bool) async -> UIImage? {
        let pages = detail.pages
        guard !pages.isEmpty else {
            return pageImageViews.first?.image
        }
        let safeIndex = min(max(0, pageIndex), pages.count - 1)
        let page = pages[safeIndex]

        if let cachedOriginal = NativeArtworkImageLoader.shared.cachedOrLocalImage(
            path: page.originalPath,
            url: page.originalUrl
        ) {
            return cachedOriginal
        }
        if preferOriginal {
            if let fetchedOriginal = await loadImageAsync(path: page.originalPath, url: page.originalUrl) {
                return fetchedOriginal
            }
        }
        if pageImageViews.indices.contains(safeIndex), let displayed = pageImageViews[safeIndex].image {
            return displayed
        }
        if let cachedPreview = NativeArtworkImageLoader.shared.cachedOrLocalImage(
            path: page.previewPath,
            url: page.previewUrl
        ) {
            return cachedPreview
        }
        return await loadImageAsync(
            path: page.previewPath ?? page.originalPath,
            url: page.previewUrl ?? page.originalUrl
        )
    }

    @objc private func handleShareTap() {
        presentShareSheet(from: shareButton, pageIndex: currentVisibleMediaPageIndex())
    }

    private func presentShareSheet(
        from sourceView: UIView,
        pageIndex: Int? = nil,
        presenter: UIViewController? = nil
    ) {
        let targetPage = pageIndex ?? currentVisibleMediaPageIndex()
        let url = URL(string: "https://www.pixiv.net/artworks/\(artworkID)")!
        let titleText = detail.title
        Task { @MainActor [weak self, weak sourceView, weak presenter] in
            guard let self else { return }
            let image = await self.resolvePageImage(at: targetPage, preferOriginal: false)
            var items: [Any] = []
            if let image {
                items.append(image)
            }
            if !titleText.isEmpty {
                items.append(titleText)
            }
            items.append(url)
            let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
            let targetPresenter = presenter ?? self
            if let pop = activity.popoverPresentationController {
                if let sourceView, sourceView.window != nil {
                    pop.sourceView = sourceView
                    pop.sourceRect = sourceView.bounds
                } else {
                    pop.sourceView = targetPresenter.view
                    pop.sourceRect = CGRect(
                        x: targetPresenter.view.bounds.midX,
                        y: targetPresenter.view.bounds.midY,
                        width: 1,
                        height: 1
                    )
                }
            }
            targetPresenter.present(activity, animated: true)
        }
    }

    private func copyPageImageToPasteboard(pageIndex: Int) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let image = await self.resolvePageImage(at: pageIndex, preferOriginal: true) {
                UIPasteboard.general.image = image
                NativeHUD.showSuccess(self.l10n("image_copied", fallback: "已复制图片"))
            } else {
                NativeHUD.showError(self.l10n("copy_image_failed", fallback: "复制图片失败"))
            }
        }
    }

    @objc private func handleOpenAuthor() {
        pauseUgoiraForLifecycle()
        let profileVC = UserProfileViewController(
            userId: detail.authorId,
            initialName: detail.authorName,
            initialAvatarPath: detail.authorAvatarPath,
            initialAvatarUrl: detail.authorAvatarUrl,
            initialFollowed: detail.isFollowed
        )
        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.enableSystemEdgeSwipeBack()
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        present(nav, animated: true)
    }

    @objc private func handleToggleFollow() {
        setFollow(!detail.isFollowed, isPrivate: false)
    }

    private func setFollow(_ follow: Bool, isPrivate: Bool) {
        let previous = detail.isFollowed
        followRequestGeneration &+= 1
        let gen = followRequestGeneration
        detail.isFollowed = follow
        PixAPHaptics.selection()
        updateFollowAppearance()
        let authorId = detail.authorId
        Task { @MainActor [weak self] in
            let ok = await NativeCoreService.shared.followAuthorWithResult(
                id: authorId,
                follow: follow,
                isPrivate: isPrivate
            )
            guard let self, self.followRequestGeneration == gen else { return }
            if !ok {
                self.detail.isFollowed = previous
                self.updateFollowAppearance()
                PixAPHaptics.notification(.error)
                NativeHUD.showError(self.l10n("failed", fallback: "失败"))
            }
        }
    }

    private func presentReverseImageSearch(with image: UIImage, from presenter: UIViewController?) {
        PixAPHaptics.impact(.light)
        let vc = ReverseImageSearchViewController(initialSource: .image(image))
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
        (presenter ?? self).present(nav, animated: true)
    }

    @objc func handleImageTap(_ gesture: UITapGestureRecognizer) {
        guard let tappedContainer = gesture.view else { return }
        let tappedIndex = tappedContainer.tag
        guard !detail.pages.isEmpty else { return }
        let safeIndex = min(max(0, tappedIndex), detail.pages.count - 1)
        let zoomOriginal = detail.zoomIsOriginal == true
        weak var viewerRef: ArtworkZoomViewController?
        // 用户决策：全屏大图直接自动播放 Ugoira 动图并配备液态玻璃风格帧进度条，不做倍速控制。
        // 用户决策：默认关闭「大图查看漫画时向右翻页」开关；开启后查看多页漫画大图采用右滑进入下一页，且每次打开漫画大图均显示「漫画右滑翻页」轻量提示。
        pauseUgoiraForLifecycle()
        let viewer = ArtworkZoomViewController(
            pages: detail.pages,
            initialIndex: safeIndex,
            isBookmarked: detail.isBookmarked,
            preferOriginal: zoomOriginal,
            hideHDToggle: zoomOriginal || detail.isUgoira,
            artworkID: artworkID,
            isUgoira: detail.isUgoira,
            isManga: isMangaArtwork,
            initialUgoiraImages: [],
            initialUgoiraDelays: [],
            initialUgoiraFrames: detail.isUgoira ? loadedUgoiraFrames : [],
            initialUgoiraImage: detail.isUgoira ? (ugoiraPlayer?.currentFrameImage ?? pageImageViews.first?.image) : nil,
            callbacks: .init(
                onSavePage: { [weak self] pageIndex in
                    self?.performSave(pageIndex: pageIndex)
                },
                onToggleBookmark: { [weak self] in
                    self?.toggleBookmark(forcePrivate: nil) { confirmed in
                        viewerRef?.syncBookmarkedState(confirmed)
                    } ?? false
                },
                onSharePage: { [weak self] pageIndex, sourceView in
                    self?.presentShareSheet(from: sourceView, pageIndex: pageIndex, presenter: viewerRef)
                },
                onCopyPage: { [weak self] pageIndex in
                    self?.copyPageImageToPasteboard(pageIndex: pageIndex)
                },
                onReverseSearchPage: { [weak self] _, image in
                    self?.presentReverseImageSearch(with: image, from: viewerRef)
                }
            )
        )
        viewerRef = viewer
        viewer.modalPresentationStyle = .fullScreen
        let zoomOptions = viewer.makeZoomOptions()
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
