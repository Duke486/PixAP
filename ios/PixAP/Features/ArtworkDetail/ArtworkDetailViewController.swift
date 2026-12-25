import ImageIO
import PixAPCore
import SafariServices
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
final class ArtworkDetailViewController: UIViewController,
    UIScrollViewDelegate,
    UITextViewDelegate,
    UIAdaptivePresentationControllerDelegate,
    UIContextMenuInteractionDelegate,
    ArtworkZoomSourceProviding {

    enum RelatedLoadState {
        case loading
        case loaded
        case empty
    }

    enum JumpButtonMode: Equatable {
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
    private let onOpenRelated: (
        _ items: [ArtworkCardItem],
        _ index: Int,
        _ zoomSource: ArtworkZoomSourceProviding?,
        _ onPresented: (ArtworkPagerViewController) -> Void
    ) -> Void
    let onBookmarkChanged: (Int, Bool) -> Void

    // Scroll containers (single-column on iPhone/compact, two-column gallery on iPad wide).
    // `DetailScrollView` yields downward pans at top-of-scroll so interactive pull-down dismiss
    // begins immediately without creating blank top bounce space.
    let phoneScrollView = DetailScrollView()
    private let phoneContentStack = UIStackView()

    private let padSplitStack = UIStackView()
    private let padLeftContainer = UIView()
    let padAmbientGlowView = UIImageView()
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
    let detailsStack = UIStackView()

    // Liquid Glass info module card (Author + Title + Meta + Caption + Tags)
    let infoGlassCard = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    let infoCardTintView = UIView()
    private let infoContentStack = UIStackView()

    // Per-page tracking for viewport-windowed progressive loading, dynamic aspect ratios, and eviction
    var renderedPages: [ArtworkDetailPayload.PageImage] = []
    var virtualizedPagesHost: VirtualizedMangaPagesHostView?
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
    var bottomEdgeReflectionAppliedKey: String?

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
    var didAttemptUgoiraAutoRepair = false
    var ugoiraPlaying = true
    weak var ugoiraPlayBadge: UIButton?
    private var lifecycleObservers: [NSObjectProtocol] = []
    var bookmarkRequestGeneration: UInt64 = 0
    var bookmarkSync = FeedBookmarkSyncTracker()
    private var followRequestGeneration: UInt64 = 0

    // Author / Info / Tags / Related views
    let authorCard = UIView()
    private let authorAvatar = UIImageView()
    private let authorNameLabel = UILabel()
    private let followButton = UIButton(type: .system)

    let seriesBannerView = SeriesBannerView()
    private let titleHeaderRow = UIStackView()
    private let titleTextStack = UIStackView()
    let titleLabel = UILabel()
    let originalTitleLabel = UILabel()
    let translationToggleButton = TranslationRevealAnimator.makeToggleButton(accessibilityLabel: "切换作品原文与译文")
    private let metaLabel = UILabel()
    let metadataBadgesView = MetadataBadgeWrapView()
    let captionTextView = UITextView()
    var lastCaptionRenderedKey: String = ""
    let tagsContainer = TagWrapView()
    private var settingsObserver: NSObjectProtocol?
    private var bookmarkObserver: NSObjectProtocol?
    weak var activeZoomViewer: ArtworkZoomViewController?

    // AI Translation state
    var showingOriginalTranslation = false
    var translatedTitle: String?
    var translatedSeriesTitle: String?
    var translatedCaption: String?
    var aiTranslatedTags: [String: String] = [:]
    var titleTranslationHandle: TranslationHandle?
    var seriesTitleTranslationHandle: TranslationHandle?
    var captionTranslationHandle: TranslationHandle?
    var tagTranslationHandles: [TranslationHandle] = []
    private var translationStateObserver: NSObjectProtocol?
    var lastTranslatedTitleSource = ""
    var lastTranslatedSeriesTitleSource = ""
    var lastTranslatedCaptionSource = ""
    var lastTranslatedTagKey = ""

    private let relatedHeaderLabel = UILabel()
    private let relatedSlotContainer = UIView()
    private weak var activeRelatedSlotView: UIView?
    private let relatedSkeletonView = RelatedSkeletonGridView()
    private let relatedEmptyView = RelatedEmptyStateView()
    let relatedMasonryView = RelatedMasonryGridView()
    var relatedState: RelatedLoadState = .loading
    private var relatedNextUrl: String?
    private var isLoadingMoreRelated = false
    weak var activeRelatedPager: ArtworkPagerViewController?
    private var relatedBookmarkGenerations: [Int: UInt64] = [:]
    private var quickJumpFinishWorkItem: DispatchWorkItem?
    private var pdfExportTask: Task<Void, Never>?
    private weak var pdfProgressAlert: UIAlertController?

    // Floating top bar (left Back + right Quick Jump [iPhone] + More circular Liquid Glass buttons)
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    let jumpButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)
    var jumpButtonMode: JumpButtonMode = .hidden

    // Centered bottom floating Liquid Glass Action Bar
    private let bottomBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let bottomStack = UIStackView()
    let bookmarkButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let commentBarButton = CommentCountBarButton()
    private let shareButton = UIButton(type: .system)
    private var bottomBarHidden = false
    var lastPhoneScrollY: CGFloat = 0
    var lastPadLeftScrollY: CGFloat = 0
    private var lastPadRightScrollY: CGFloat = 0
    private var didFetchDetail = false
    var didCompleteDetailFetch = false
    private var commentCountIsLowerBound = false
    var isMangaArtwork: Bool
    var initialMangaPageIndex: Int = 0
    var didApplyInitialMangaPageJump = false
    var lastRecordedMangaProgressPage: Int?
    let mangaProgressOrigin: MangaProgressOriginContext
    private var isNavigatingToTag = false
    private var padCommentsSheetTransition: PadBottomGlassSheetTransition?

    // 用户决策：首次打开大于 3 张图的作品时，淡入全屏暗化聚光灯引导高亮右上角下翻按钮，
    // 并在引导出现前短暂锁定顶部滚动防止手快下翻导致按钮变成回顶；点击「我知道了」或点下翻按钮后永久不再显示。
    var multiPageJumpGuideView: MultiPageJumpCoachMarkView?
    var scrollLockedForMultiPageGuide = false
    var scrollUnlockSafetyWorkItem: DispatchWorkItem?
    var isViewCurrentlyVisible = false
    private var statsRecordedArtworkID: Int?
    var pendingMultiPageGuideRecheckAfterModal = false

    /// Fired whenever the multi-page spotlight coach mark is shown (`true`) or dismissed/torn down (`false`),
    /// allowing `ArtworkPagerViewController` to lock/unlock horizontal artwork paging.
    var onMultiPageJumpGuideVisibilityChanged: ((Bool) -> Void)?

    // 用户决策：多图详情页「下翻直达简介」引导出现前的预锁定阶段与引导展示期间均须阻止左右滑切换作品与边缘/下拉返回，避免手快绕过引导。
    var isBlockingInteractionForMultiPageJumpGuide: Bool {
        multiPageJumpGuideView != nil || scrollLockedForMultiPageGuide
    }

    init(
        card: ArtworkCardItem,
        nsfwMode: String,
        onDismiss: @escaping () -> Void,
        onDismissToHome: @escaping () -> Void,
        onOpenRelated: @escaping (
            _ items: [ArtworkCardItem],
            _ index: Int,
            _ zoomSource: ArtworkZoomSourceProviding?,
            _ onPresented: (ArtworkPagerViewController) -> Void
        ) -> Void,
        onBookmarkChanged: @escaping (Int, Bool) -> Void
    ) {
        self.artworkID = card.id
        self.initialCard = card
        self.isMangaArtwork = card.isManga
        self.mangaProgressOrigin = MangaProgressOriginContext.capture(illustId: card.id)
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
        quickJumpFinishWorkItem?.cancel()
        pdfExportTask?.cancel()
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
        if let observer = bookmarkObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func l10n(_ key: String, fallback: String) -> String {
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
            self.applyTopSafeInsetIfNeeded()
            self.updatePadLeftVerticalAlignment()
            self.rebuildMoreMenu()
            self.updateFollowAppearance()
            self.renderDetails()
        }

        bookmarkObserver = NotificationCenter.default.addObserver(
            forName: .pixapIllustBookmarkDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleExternalBookmarkNotification(notification)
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
        applyTopSafeInsetIfNeeded()
        updatePadLeftVerticalAlignment()
        updatePadRightScrollInsets()
        updateJumpButtonState(animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateResponsiveLayout(force: false)
        applyTopSafeInsetIfNeeded()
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
            MainActor.assumeIsolated {
                self?.ugoiraPlayer?.handleMemoryWarning()
                self?.evictOffscreenPageBitmapsForMemoryWarning()
            }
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
        recordMangaContinueReadingIfEligible()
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
            quickJumpFinishWorkItem?.cancel()
            quickJumpFinishWorkItem = nil
            pdfExportTask?.cancel()
            pdfExportTask = nil
            stopAndReleaseUgoira()
            mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
            mediaImageTokens.removeAll()
            pageLoadTokens.values.flatMap { $0 }.forEach { NativeArtworkImageLoader.shared.cancel($0) }
            pageLoadTokens.removeAll()
            NativeArtworkImageLoader.shared.cancel(avatarImageToken)
            avatarImageToken = nil
            pageImageViews.forEach { $0.image = nil }
            virtualizedPagesHost?.clearAllMountedSlots()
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
        if viewControllerToPresent.presentationController?.delegate == nil {
            viewControllerToPresent.presentationController?.delegate = self
        }
        super.present(viewControllerToPresent, animated: flag, completion: completion)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        recheckMultiPageJumpGuideAfterModalDismissal()
        syncUgoiraPlaybackState()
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

    func resolvedContainerSize() -> CGSize {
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
        if UIDevice.current.isPadOrMac(for: size) {
            // 用户决策：iPad 与 iPhone Duo 全屏内屏横屏始终双栏；竖屏由「竖屏状态作品布局」决定（默认双栏，兼容内屏竖屏 669pt）。
            shouldTwoColumn = (isLandscape || settings.padPortraitTwoColumn) && size.width >= 640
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
            if isTwoColumnActive {
                refreshPadAmbientGlowIfNeeded(animated: false)
            } else {
                refreshBottomEdgeReflectionIfNeeded(animated: false)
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
            virtualizedPagesHost?.setShowsBottomReflection(false)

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
            refreshPadAmbientGlowIfNeeded(animated: false)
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
            virtualizedPagesHost?.setShowsBottomReflection(true)
            applyTopSafeInsetIfNeeded()
            phoneContentStack.addArrangedSubview(mediaStack)
            phoneContentStack.addArrangedSubview(detailsStack)
            phoneContentStack.setCustomSpacing(-42, after: mediaStack)
            phoneContentStack.bringSubviewToFront(detailsStack)
            refreshBottomEdgeReflectionIfNeeded(animated: false)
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

        // 用户决策：偏好设置开启「图片避让状态栏」时，iPad 双列长图/漫画顶部也保留安全区避让状态栏（Mac 端为 0pt 不受影响）。
        let avoidStatusBar = PixAPRuntime.shared.settings.detailArtworkAvoidStatusBar
        let minTopInset: CGFloat = avoidStatusBar ? view.safeAreaInsets.top : 0
        padLeftScroll.topEdgeEffect.isHidden = minTopInset <= 0.5
        if minTopInset > 0.5 {
            padLeftScroll.topEdgeEffect.style = .soft
        }

        let targetInset: UIEdgeInsets
        let centered = totalMediaHeight < (viewportH - minTopInset) - 12
        isPadVerticallyCentered = centered
        if totalMediaHeight < viewportH - minTopInset {
            let vPad = max(minTopInset, floor((viewportH - totalMediaHeight) / 2.0))
            let bottomPad = max(0, floor(viewportH - totalMediaHeight - vPad))
            targetInset = UIEdgeInsets(top: vPad, left: 0, bottom: bottomPad, right: 0)
            if padLeftScroll.alwaysBounceVertical {
                padLeftScroll.alwaysBounceVertical = false
            }
        } else {
            // Keep the bottom of the artwork column flush with the viewport edge (zero trailing blank gap).
            targetInset = UIEdgeInsets(top: minTopInset, left: 0, bottom: 0, right: 0)
            if !padLeftScroll.alwaysBounceVertical {
                padLeftScroll.alwaysBounceVertical = true
            }
        }

        if abs(padLeftScroll.contentInset.top - targetInset.top) > 0.5 ||
            abs(padLeftScroll.contentInset.bottom - targetInset.bottom) > 0.5 {
            let wasAtInitialTop = !padLeftScroll.isDragging && !padLeftScroll.isDecelerating
                && padLeftScroll.contentOffset.y <= -padLeftScroll.contentInset.top + 4
            padLeftScroll.contentInset = targetInset
            if wasAtInitialTop {
                lastPadLeftScrollY = -targetInset.top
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

    func updatePadAmbientGlowVisibility(animated: Bool) {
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
            backButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),
            backButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),

            moreButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            moreButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),
            moreButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),

            jumpButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -8),
            jumpButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            jumpButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),
            jumpButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),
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
                if multiPageJumpGuideView != nil && (!didCompleteDetailFetch || mediaStack.bounds.height <= 20) {
                    // Preserve active spotlight guide across intermediate layout frames until dimensions stabilize.
                    nextMode = .toInfo
                } else {
                    let infoTopInView = infoGlassCard.convert(CGPoint.zero, to: view).y
                    // For known multi-page artworks whose full detail payload hasn't returned yet,
                    // show the jump-to-info button immediately based on estimated total media height
                    // so the first-time spotlight guide appears right on `viewDidAppear` without waiting for network.
                    let estimatedMultiPageBelow = !didCompleteDetailFetch
                        && effectivePageCount > 1
                        && estimatedMultiPageMediaHeightExceedsViewport()
                    let infoBelowScreen = (infoTopInView > view.bounds.height - 44) || estimatedMultiPageBelow
                    nextMode = infoBelowScreen ? .toInfo : .hidden
                }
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

    func performQuickJump(emitHaptic: Bool) {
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
            quickJumpFinishWorkItem?.cancel()
            isJumpingToDetails = true
            updateVisibleMediaPages(force: true, prioritizeLastPage: true)
            phoneScrollView.layoutIfNeeded()
            let infoRectInScroll = infoGlassCard.convert(infoGlassCard.bounds, to: phoneScrollView)
            let desiredTopClearance = view.safeAreaInsets.top + 64
            let minOffsetY = -phoneScrollView.contentInset.top
            let maxOffsetY = max(minOffsetY, phoneScrollView.contentSize.height - phoneScrollView.bounds.height + phoneScrollView.contentInset.bottom)
            let targetY = min(max(minOffsetY, infoRectInScroll.minY - desiredTopClearance), maxOffsetY)
            phoneScrollView.setContentOffset(CGPoint(x: 0, y: targetY), animated: !reduceMotion)
            let finishWork = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.quickJumpFinishWorkItem = nil
                self.isJumpingToDetails = false
                self.updateVisibleMediaPages(force: true, prioritizeLastPage: true)
                self.checkRelatedFillAndPagination()
            }
            quickJumpFinishWorkItem = finishWork
            DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.05 : 0.42), execute: finishWork)
        }
    }

    // 用户决策：精简作品详情右上角三点菜单，移除已由底栏承载的保存全部原图/分享及与分享重复的复制链接；
    // 仅保留多图导出 PDF、复制原图、复制作品信息及屏蔽操作。
    private func rebuildMoreMenu() {
        let isMultiPage = effectivePageCount > 1 && !detail.isUgoira
        var primaryItems: [UIMenuElement] = []

        if isMultiPage {
            let exportPDF = UIAction(
                title: l10n("export_as_pdf", fallback: "导出为 PDF"),
                image: UIImage(systemName: "doc.richtext")
            ) { [weak self] _ in
                guard let self else { return }
                self.exportAllPagesAsPDF(sourceView: self.moreButton)
            }
            primaryItems.append(exportPDF)
        }

        let copyImage = UIAction(
            title: l10n("copy_original_image", fallback: "复制原图"),
            image: UIImage(systemName: "photo.on.rectangle")
        ) { [weak self] _ in
            guard let self else { return }
            self.copyPageImageToPasteboard(pageIndex: self.currentVisibleMediaPageIndex())
        }
        let copyInfo = UIAction(
            title: l10n("copy_artwork_info", fallback: "复制作品信息"),
            image: UIImage(systemName: "doc.on.doc")
        ) { [weak self] _ in
            guard let self else { return }
            UIPasteboard.general.string = "\(self.detail.title) - \(self.detail.authorName) (https://www.pixiv.net/artworks/\(self.artworkID))"
            NativeHUD.showSuccess(self.l10n("info_copied", fallback: "已复制作品信息"))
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
        if PixAPRuntime.shared.settings.longPressDirectDownload {
            let editBookmark = UIAction(
                title: l10n("edit_bookmark_tags", fallback: "编辑收藏与标签"),
                image: UIImage(systemName: "tag")
            ) { [weak self] _ in
                self?.presentBookmarkTagEditor()
            }
            primaryItems.append(editBookmark)
        }
        let dangerMenu = UIMenu(options: .displayInline, children: [muteWork, muteAuthor])
        primaryItems.append(contentsOf: [copyImage, copyInfo, dangerMenu])
        moreButton.menu = UIMenu(title: "", children: primaryItems)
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

        // 用户决策：详情页底栏爱心长按直接执行私密收藏并弹出底部轻提示「已私密收藏」。
        configureBottomButton(bookmarkButton, symbol: "heart", label: l10n("bookmark", fallback: "收藏"), action: #selector(handleBookmarkTap))
        bookmarkButton.showsMenuAsPrimaryAction = false
        bookmarkButton.menu = nil
        let heartLongPress = UILongPressGestureRecognizer(target: self, action: #selector(handleBookmarkLongPress(_:)))
        heartLongPress.minimumPressDuration = 0.4
        bookmarkButton.addGestureRecognizer(heartLongPress)

        // 用户决策：底栏保存按钮与分享按钮均不设置长按操作；保存按钮点击永远保存全部，单张保存请点开大图再存。
        configureBottomButton(saveButton, symbol: "arrow.down.circle", label: l10n("save_original_image", fallback: "保存原图"), action: #selector(handleSaveTap))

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

        captionTextView.isEditable = false
        captionTextView.isScrollEnabled = false
        captionTextView.isSelectable = true
        captionTextView.backgroundColor = .clear
        captionTextView.textContainerInset = .zero
        captionTextView.textContainer.lineFragmentPadding = 0
        captionTextView.font = .preferredFont(forTextStyle: .body)
        captionTextView.adjustsFontForContentSizeCategory = true
        captionTextView.textColor = .label
        captionTextView.dataDetectorTypes = [.link]
        captionTextView.delegate = self
        captionTextView.setContentCompressionResistancePriority(.required, for: .vertical)
        captionTextView.setContentHuggingPriority(.required, for: .vertical)
        updateCaptionLinkColors()

        tagsContainer.onSelectTag = { [weak self] tag in
            self?.navigateToTagSearch(tag)
        }
        tagsContainer.makeTagMenu = { [weak self] tag, chipLabel, bilingualTranslation in
            SubscriptionQuickAddMenuHelper.makeTagMenu(
                rawTag: tag.name,
                displayName: bilingualTranslation,
                menuTitle: chipLabel,
                sourceMode: .illust,
                onSearch: { [weak self] raw in self?.navigateToTagSearch(raw) },
                presenterProvider: { [weak self] in self }
            )
        }

        // 用户决策：作品详情页不展示「作者其他作品」横条。
        [authorCard, seriesBannerView, titleHeaderRow, metaLabel, metadataBadgesView, captionTextView, tagsContainer]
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
            self.onOpenRelated(allItems, idx, self) { [weak self] pager in
                self?.activeRelatedPager = pager
                pager.onBookmarkChanged = { [weak self] id, bookmarked in
                    guard let self, var related = self.detail.related else { return }
                    var changed = false
                    for i in related.indices where related[i].id == id {
                        if related[i].isBookmarked != bookmarked {
                            related[i] = related[i].withBookmarked(bookmarked)
                            changed = true
                        }
                    }
                    if changed {
                        self.detail.related = related
                        self.relatedMasonryView.updateBookmarked(id: id, bookmarked: bookmarked, animated: false)
                    }
                }
            }
        }
        relatedMasonryView.onToggleBookmark = { [weak self] item, _ in
            self?.handleRelatedCardBookmarkToggle(item, forcePrivate: nil)
        }
        relatedMasonryView.onPrivateBookmark = { [weak self] item, _ in
            self?.handleRelatedCardBookmarkToggle(item, forcePrivate: true)
        }
        relatedMasonryView.onDirectDownloadAll = { item in
            ArtworkCardDirectDownloadLongPressHandler.triggerDirectDownloadAllPages(for: item)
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

    func renderDetails() {
        authorNameLabel.text = detail.authorName
        applyCurrentTitlePresentation(animated: false)
        titleHeaderRow.isHidden = detail.title.isEmpty && plainCaptionText(from: detail.caption).isEmpty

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

        let cleanCaption = plainCaptionText(from: detail.caption)
        applyCurrentCaptionPresentation(originalCaption: cleanCaption, animated: false)
        captionTextView.isHidden = cleanCaption.isEmpty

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

    private func resolvedRelatedGridWidth() -> CGFloat {
        if relatedSlotContainer.bounds.width > 20 {
            return relatedSlotContainer.bounds.width
        }
        let containerSize = resolvedContainerSize()
        if isTwoColumnActive {
            return max(240, floor(containerSize.width * 0.44 - 32))
        }
        return max(240, floor(containerSize.width - 24))
    }

    private func renderRelatedArtworks() {
        let cols = resolvedRelatedColumns(for: resolvedContainerSize(), twoColumn: isTwoColumnActive)
        let targetWidth = resolvedRelatedGridWidth()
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
                nsfwMode: detail.nsfwMode,
                targetWidth: targetWidth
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
            relatedMasonryView.configure(items: [], columns: cols, nsfwMode: detail.nsfwMode, targetWidth: targetWidth)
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

    /// Direct bookmark heart toggle on a related artwork card: mirrors `ArtworkGridCell`
    /// with optimistic UI update, rollback on failure, haptics, and `settings.defaultPrivateLike`.
    private func handleRelatedCardBookmarkToggle(_ item: ArtworkCardItem, forcePrivate: Bool?) {
        let id = item.id
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self else { return }
            let loggedIn = await PixAPRuntime.shared.auth.isLoggedIn()
            guard loggedIn else {
                PixAPNavigationBus.navigate(.login)
                return
            }
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else { return }
            guard var related = self.detail.related,
                  let idx = related.firstIndex(where: { $0.id == id }) else {
                return
            }
            let previous = related[idx].isBookmarked
            let optimistic = (forcePrivate == true) ? true : !previous
            let gen = (self.relatedBookmarkGenerations[id] ?? 0) &+ 1
            self.relatedBookmarkGenerations[id] = gen

            related[idx] = related[idx].withBookmarked(optimistic)
            self.detail.related = related
            self.relatedMasonryView.updateBookmarked(id: id, bookmarked: optimistic, animated: true)
            PixAPHaptics.impact(.light)

            let confirmed: Bool?
            if forcePrivate == true {
                let ok = await NativeCoreService.shared.setArtworkBookmarked(
                    id: id,
                    bookmarked: true,
                    isPrivate: true,
                    expectedScope: requestScope
                )
                confirmed = ok ? true : nil
            } else {
                confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                    id: id,
                    currentlyBookmarked: previous,
                    forcePrivate: nil,
                    expectedScope: requestScope
                )
            }
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope),
                  self.relatedBookmarkGenerations[id] == gen else { return }

            if let confirmed {
                if forcePrivate == true && confirmed {
                    PrivateBookmarkFeedback.showPrivateBookmarkedTip()
                }
                if var latest = self.detail.related,
                   let latestIdx = latest.firstIndex(where: { $0.id == id }),
                   latest[latestIdx].isBookmarked != confirmed {
                    latest[latestIdx] = latest[latestIdx].withBookmarked(confirmed)
                    self.detail.related = latest
                    self.relatedMasonryView.updateBookmarked(id: id, bookmarked: confirmed, animated: false)
                }
            } else {
                if var latest = self.detail.related,
                   let rollbackIdx = latest.firstIndex(where: { $0.id == id }) {
                    latest[rollbackIdx] = latest[rollbackIdx].withBookmarked(previous)
                    self.detail.related = latest
                    self.relatedMasonryView.updateBookmarked(id: id, bookmarked: previous, animated: false)
                }
                PixAPHaptics.notification(.error)
                let lang = PixAPRuntime.shared.settings.language
                let actionLabel = optimistic
                    ? PixAPL10n.text("bookmark", language: lang, fallback: "收藏")
                    : PixAPL10n.text("unbookmark", language: lang, fallback: "取消收藏")
                let failedLabel = PixAPL10n.text("failed", language: lang, fallback: "失败")
                let separator = (lang == .enUS || lang == .ko) ? " " : ""
                NativeHUD.showError("\(actionLabel)\(separator)\(failedLabel)")
            }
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
            self.activeRelatedPager?.updateItems(current)
            self.updateVisibleRelatedCards(force: true)
            DispatchQueue.main.async { [weak self] in
                self?.checkRelatedFillAndPagination()
            }
        }
    }

    // MARK: - ArtworkZoomSourceProviding (Related Artworks Pager)

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard relatedState == .loaded,
              activeRelatedSlotView === relatedMasonryView,
              !relatedMasonryView.isHidden else {
            return nil
        }
        // Flush pending Auto Layout height changes (e.g. related items paginated in the background
        // while `activeRelatedPager` was covering this detail VC) so `contentSize.height` is exact.
        view.layoutIfNeeded()
        let activeScroll = isTwoColumnActive ? padRightScroll : phoneScrollView
        if let cardFrame = relatedMasonryView.frameForItem(id: id), activeScroll.bounds.height > 20 {
            let rectInScroll = relatedMasonryView.convert(cardFrame, to: activeScroll)
            let visibleRect = CGRect(origin: activeScroll.contentOffset, size: activeScroll.bounds.size)
            if !visibleRect.intersects(rectInScroll) {
                let minY = -activeScroll.adjustedContentInset.top
                let maxY = max(minY, activeScroll.contentSize.height - activeScroll.bounds.height + activeScroll.adjustedContentInset.bottom)
                let desiredY = rectInScroll.midY - activeScroll.bounds.height * 0.5
                let clampedY = min(max(desiredY, minY), maxY)
                activeScroll.setContentOffset(CGPoint(x: activeScroll.contentOffset.x, y: clampedY), animated: false)
                activeScroll.layoutIfNeeded()
                updateVisibleRelatedCards(force: true)
            }
        }
        return relatedMasonryView.ensureMountedSourceImageView(for: id)
    }

    func requestMoreArtworksForPager() {
        loadMoreRelated()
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
        cfg.contentInsets = PixAPLayoutTokens.followCapsuleContentInsets
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: PixAPLayoutTokens.followCapsuleFontSize, weight: .semibold)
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

    func updateBookmarkAppearance() {
        var cfg = bookmarkButton.configuration
        cfg?.image = UIImage(
            systemName: detail.isBookmarked ? "heart.fill" : "heart",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium)
        )
        cfg?.baseForegroundColor = detail.isBookmarked ? .systemPink : .label
        bookmarkButton.configuration = cfg
    }

    // MARK: - Instant Non-Blocking Core Fetch

    private func fetchFullDetail() {
        guard !didFetchDetail else { return }
        didFetchDetail = true

        let id = artworkID
        let initialIsAI = initialCard.isAI
        let bookmarkGenAtFetchStart = bookmarkRequestGeneration
        let bookmarkSeqAtFetchStart = IllustBookmarkSyncCoordinator.shared.currentSeq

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
            guard var decoded = fetched else {
                self.releaseScrollLockIfMultiPageGuideUnavailable()
                return
            }
            self.didCompleteDetailFetch = true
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
            if self.bookmarkRequestGeneration != bookmarkGenAtFetchStart {
                // Preserve in-flight or confirmed user bookmark mutation triggered while detail was loading.
                decoded.isBookmarked = self.detail.isBookmarked
            } else if let confirmed = IllustBookmarkSyncCoordinator.shared.confirmedEntry(for: id),
                      confirmed.seq > bookmarkSeqAtFetchStart {
                decoded.isBookmarked = confirmed.isBookmarked
            }
            self.detail = decoded
            self.rebuildMoreMenu()
            // Always run `renderMediaPages()` once full detail arrives (`|f0` -> `|f1`) so even same-URL
            // medium-quality artworks promote from placeholder Tier 1 to Tier 3 and apply authoritative ratios.
            self.renderMediaPages()
            self.applyTopSafeInsetIfNeeded()
            if decoded.isUgoira {
                self.fetchUgoiraFramesAsyncIfNeeded()
            }
            self.renderDetails()
            self.recordBrowsingStatsIfVisible()
            self.view.layoutIfNeeded()
            self.applyPendingMangaResumePageIfNeeded()
            self.recordMangaContinueReadingIfEligible(pageIndex: self.initialMangaPageIndex > 0 ? self.initialMangaPageIndex : self.currentVisibleMediaPageIndex())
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
                self.detail.related = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: page.items, sinceSeq: bookmarkSeqAtFetchStart)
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
            self.detail.related = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: retryPage.items, sinceSeq: bookmarkSeqAtFetchStart)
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

    @objc private func handleBookmarkLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        setBookmarked(true, isPrivate: true, showPrivateTip: true)
    }

    func triggerToggleBookmarkFromKeyboard() {
        toggleBookmark(forcePrivate: nil)
    }

    func triggerSaveFromKeyboard() {
        handleSaveTap()
    }

    func currentVisibleMediaPageIndex() -> Int {
        guard !renderedPages.isEmpty else { return 0 }
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let viewportTop = activeScroll.contentOffset.y
        let viewportCenterY = viewportTop + max(activeScroll.bounds.height, 200) * 0.45
        if let host = virtualizedPagesHost {
            let localCenterY = host.convert(CGPoint(x: 0, y: viewportCenterY), from: activeScroll).y
            return min(max(0, host.pageIndexClosest(toY: localCenterY)), max(0, detail.pages.count - 1))
        }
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

    func performSave(pageIndex: Int) {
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

    // 用户决策：详情页保存统一直接执行不弹确认框；底栏保存按钮无长按，点击永远保存全部（想保存单张自己点开大图再存）。
    @objc private func handleSaveTap() {
        PixAPHaptics.impact(.medium)
        if effectivePageCount > 1 && !detail.isUgoira {
            performSaveAllPages()
        } else {
            performSave(pageIndex: 0)
        }
    }

    // MARK: - Media Page Long-Press Context Menu (Aligned with Photo Viewer, without Translate)

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        if PixAPRuntime.shared.settings.longPressDirectDownload { return nil }
        guard let targetView = interaction.view else { return nil }
        let pageIndex = targetView.tag
        guard !detail.pages.isEmpty else { return nil }
        let safeIndex = min(max(0, pageIndex), detail.pages.count - 1)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let saveAction = UIAction(
                title: self.l10n("save_original_image", fallback: "保存原图"),
                image: UIImage(systemName: "arrow.down.circle")
            ) { [weak self] _ in
                self?.performSave(pageIndex: safeIndex)
            }
            let copyAction = UIAction(
                title: self.l10n("copy_original_image", fallback: "复制原图"),
                image: UIImage(systemName: "photo.on.rectangle")
            ) { [weak self] _ in
                self?.copyPageImageToPasteboard(pageIndex: safeIndex)
            }
            let reverseSearchAction = UIAction(
                title: self.l10n("reverse_image_search", fallback: "以图搜图"),
                image: UIImage(systemName: "photo.badge.magnifyingglass")
            ) { [weak self] _ in
                self?.reverseSearchPage(at: safeIndex)
            }
            return UIMenu(title: "", children: [saveAction, copyAction, reverseSearchAction])
        }
    }

    private func reverseSearchPage(at pageIndex: Int) {
        if let displayed = mediaPageImageView(at: pageIndex)?.image {
            presentReverseImageSearch(with: displayed, from: self)
            return
        }
        guard renderedPages.indices.contains(pageIndex) else { return }
        let page = renderedPages[pageIndex]
        if let cached = NativeArtworkImageLoader.shared.cachedOrLocalImage(path: page.previewPath, url: page.previewUrl)
            ?? NativeArtworkImageLoader.shared.cachedOrLocalImage(path: page.originalPath, url: page.originalUrl) {
            presentReverseImageSearch(with: cached, from: self)
            return
        }
        let targetPath = page.previewPath ?? page.originalPath
        let targetUrl = page.previewUrl ?? page.originalUrl
        NativeArtworkImageLoader.shared.loadImage(path: targetPath, url: targetUrl, priority: true) { [weak self] image in
            guard let self else { return }
            if let image {
                self.presentReverseImageSearch(with: image, from: self)
            } else {
                NativeHUD.showError(self.l10n("load_failed", fallback: "加载图片失败"))
            }
        }
    }

    // MARK: - Multi-Page Single-File PDF Export (Zero External Dependencies)

    private func exportAllPagesAsPDF(sourceView: UIView) {
        let pages = detail.pages
        guard pages.count > 1, !detail.isUgoira else { return }

        pdfExportTask?.cancel()
        let artworkId = artworkID
        let rawTitle = detail.title
        let totalPages = pages.count

        let progressAlert = UIAlertController(
            title: l10n("exporting_pdf_title", fallback: "正在生成 PDF"),
            message: "0 / \(totalPages)",
            preferredStyle: .alert
        )
        progressAlert.addAction(UIAlertAction(title: l10n("cancel", fallback: "取消"), style: .cancel) { [weak self] _ in
            self?.pdfExportTask?.cancel()
            self?.pdfExportTask = nil
        })
        pdfProgressAlert = progressAlert
        present(progressAlert, animated: true)

        pdfExportTask = Task { @MainActor [weak self, weak sourceView] in
            guard let self else { return }
            defer { self.pdfExportTask = nil }

            var resolvedFileURLs: [URL] = []
            resolvedFileURLs.reserveCapacity(totalPages)

            for (idx, page) in pages.enumerated() {
                if Task.isCancelled {
                    await self.dismissPDFProgressAlertIfNeeded()
                    return
                }
                if let fileURL = await Self.resolvePageFileURLForPDF(page) {
                    resolvedFileURLs.append(fileURL)
                }
                if Task.isCancelled {
                    await self.dismissPDFProgressAlertIfNeeded()
                    return
                }
                self.pdfProgressAlert?.message = "\(idx + 1) / \(totalPages)"
            }

            guard !Task.isCancelled else {
                await self.dismissPDFProgressAlertIfNeeded()
                return
            }

            guard !resolvedFileURLs.isEmpty else {
                await self.dismissPDFProgressAlertIfNeeded()
                NativeHUD.showError(self.l10n("export_pdf_failed", fallback: "导出 PDF 失败"))
                return
            }

            let renderTask = Task.detached(priority: .userInitiated) {
                Self.renderPagesToTemporaryPDF(
                    fileURLs: resolvedFileURLs,
                    title: rawTitle,
                    artworkId: artworkId
                )
            }
            let pdfURL: URL? = await withTaskCancellationHandler {
                await renderTask.value
            } onCancel: {
                renderTask.cancel()
            }

            await self.dismissPDFProgressAlertIfNeeded()

            guard !Task.isCancelled else {
                if let pdfURL {
                    try? FileManager.default.removeItem(at: pdfURL)
                }
                return
            }

            guard let pdfURL else {
                NativeHUD.showError(self.l10n("export_pdf_failed", fallback: "导出 PDF 失败"))
                return
            }

            guard self.view.window != nil, !self.isBeingDismissed else {
                try? FileManager.default.removeItem(at: pdfURL)
                return
            }

            let activity = UIActivityViewController(activityItems: [pdfURL], applicationActivities: nil)
            activity.completionWithItemsHandler = { _, _, _, _ in
                try? FileManager.default.removeItem(at: pdfURL)
            }
            if let pop = activity.popoverPresentationController {
                if let sourceView, sourceView.window != nil {
                    pop.sourceView = sourceView
                    pop.sourceRect = sourceView.bounds
                } else if self.moreButton.window != nil {
                    pop.sourceView = self.moreButton
                    pop.sourceRect = self.moreButton.bounds
                } else {
                    pop.sourceView = self.view
                    pop.sourceRect = CGRect(
                        x: self.view.bounds.midX,
                        y: self.view.bounds.midY,
                        width: 1,
                        height: 1
                    )
                }
            }
            self.present(activity, animated: true)
        }
    }

    private func dismissPDFProgressAlertIfNeeded() async {
        guard let alert = pdfProgressAlert else { return }
        pdfProgressAlert = nil
        guard alert.presentingViewController != nil else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            alert.dismiss(animated: true) {
                continuation.resume()
            }
        }
    }

    private static func resolvePageFileURLForPDF(_ page: ArtworkDetailPayload.PageImage) async -> URL? {
        let localCandidates = [page.originalPath, page.previewPath, page.lowPreviewPath]
        for rawPath in localCandidates {
            if let path = rawPath, !path.isEmpty {
                let resolved = DemoAssetBundle.filePath(for: path) ?? path
                if FileManager.default.fileExists(atPath: resolved) {
                    return URL(fileURLWithPath: resolved)
                }
            }
        }
        let remoteCandidates = [page.originalUrl, page.previewUrl, page.lowPreviewUrl]
        for rawUrl in remoteCandidates {
            guard let urlStr = rawUrl, !urlStr.isEmpty else { continue }
            if let fileURL = try? await PixAPRuntime.shared.imagePipeline.fetchImageFileURL(for: urlStr) {
                return fileURL
            }
        }
        return nil
    }

    private nonisolated static func sanitizedPDFFileName(title: String, artworkId: Int) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet(charactersIn: "/\\:?*\"<>|\n\r\t\0")
        let cleaned = trimmed
            .components(separatedBy: forbidden)
            .joined(separator: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". _"))
        if cleaned.isEmpty {
            return "PixAP_\(artworkId).pdf"
        }
        let capped = String(cleaned.prefix(56))
        return "\(capped)_\(artworkId).pdf"
    }

    private nonisolated static func renderPagesToTemporaryPDF(
        fileURLs: [URL],
        title: String,
        artworkId: Int
    ) -> URL? {
        let fileName = sanitizedPDFFileName(title: title, artworkId: artworkId)
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString.prefix(8))_\(fileName)")
        try? FileManager.default.removeItem(at: destination)

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: title.isEmpty ? "Pixiv #\(artworkId)" : title,
            kCGPDFContextCreator as String: "PixAP",
        ]

        var wroteAnyPage = false
        let maxPageSide: CGFloat = 4096
        let sourceOptions: CFDictionary = [kCGImageSourceShouldCache: false] as CFDictionary
        let thumbOptions: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPageSide),
        ] as CFDictionary
        let renderer = UIGraphicsPDFRenderer(bounds: .zero, format: format)
        do {
            try renderer.writePDF(to: destination) { ctx in
                for fileURL in fileURLs {
                    if Task.isCancelled { break }
                    autoreleasepool {
                        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions),
                              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else {
                            return
                        }
                        let pageRect = CGRect(
                            origin: .zero,
                            size: CGSize(width: max(1, cgImage.width), height: max(1, cgImage.height))
                        )
                        ctx.beginPage(withBounds: pageRect, pageInfo: [:])
                        UIImage(cgImage: cgImage).draw(in: pageRect)
                        wroteAnyPage = true
                    }
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }

        if Task.isCancelled || !wroteAnyPage {
            try? FileManager.default.removeItem(at: destination)
            return nil
        }
        return destination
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
                // 用户决策：iOS 26 手机端半高弹窗不硬编码 preferredCornerRadius，交由系统按屏幕硬件圆角同心契合，消除底部边缘缝隙。
            }
        }
        present(nav, animated: true)
    }

    /// Dismisses the full contiguous chain of nested `ArtworkPagerViewController` instances
    /// (e.g. opened via related artworks) before navigating to tag search,
    /// ensuring no orphaned detail pagers remain stacked behind the search results sheet.
    private func navigateToTagSearch(_ tag: String) {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isNavigatingToTag, !isBeingDismissed else { return }
        isNavigatingToTag = true

        var topPager: UIViewController?
        if let ownPager = parent?.parent as? ArtworkPagerViewController {
            topPager = ownPager
        } else if let ownPager = parent as? ArtworkPagerViewController {
            topPager = ownPager
        }
        while let currentPager = topPager,
              let parentPager = currentPager.presentingViewController as? ArtworkPagerViewController {
            topPager = parentPager
        }

        let dismissHost = topPager?.presentingViewController ?? presentingViewController
        if let dismissHost, dismissHost.presentedViewController != nil {
            dismissHost.dismiss(animated: true) {
                // Defer one runloop turn so UIKit's `.zoom` dismissal fully settles
                // before presenting the Search Results modal stack.
                DispatchQueue.main.async {
                    NativeCoreService.shared.openTag(trimmed)
                }
            }
        } else {
            isNavigatingToTag = false
            NativeCoreService.shared.openTag(trimmed)
        }
    }

    private func openSeriesDetail(seriesId: Int, title: String) {
        let seriesVC = NativeSeriesDetailViewController(
            seriesId: seriesId,
            initialTitle: title
        )
        let nav = UINavigationController(rootViewController: seriesVC)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    private func loadImageAsync(path: String?, url: String?) async -> UIImage? {
        // Fast synchronous RAM lookup (zero disk I/O on MainActor).
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: path, url: url) {
            return cached
        }
        guard (path?.isEmpty == false) || (url?.isEmpty == false) else { return nil }

        // Perform local disk decode strictly off the main thread.
        if let localPath = path, !localPath.isEmpty {
            let localImg: UIImage? = await Task.detached(priority: .userInitiated) {
                NativeArtworkImageLoader.shared.cachedOrLocalImage(path: localPath, url: nil)
            }.value
            guard view.window != nil || presentedViewController?.view.window != nil else { return nil }
            if let localImg {
                return localImg
            }
        }

        let loaded: UIImage? = await withCheckedContinuation { continuation in
            NativeArtworkImageLoader.shared.loadImage(path: path, url: url, priority: true) { image in
                continuation.resume(returning: image)
            }
        }
        guard view.window != nil || presentedViewController?.view.window != nil else { return nil }
        return loaded
    }

    private func resolvePageImage(at pageIndex: Int, preferOriginal: Bool) async -> UIImage? {
        let pages = detail.pages
        guard !pages.isEmpty else {
            return mediaPageImageView(at: 0)?.image
        }
        let safeIndex = min(max(0, pageIndex), pages.count - 1)
        let page = pages[safeIndex]

        if let cachedOriginal = NativeArtworkImageLoader.shared.cachedImage(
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
        if let displayed = mediaPageImageView(at: safeIndex)?.image {
            return displayed
        }
        if let cachedPreview = NativeArtworkImageLoader.shared.cachedImage(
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
            let targetPresenter = presenter ?? self
            guard targetPresenter.view.window != nil, !targetPresenter.isBeingDismissed else { return }
            var items: [Any] = []
            if let image {
                items.append(image)
            }
            if !titleText.isEmpty {
                items.append(titleText)
            }
            items.append(url)
            let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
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
            let image = await self.resolvePageImage(at: pageIndex, preferOriginal: true)
            guard self.view.window != nil || self.presentedViewController?.view.window != nil else { return }
            if let image {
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
            initialFollowed: detail.isFollowed,
            entrySourceMode: .illust
        )
        PixAPProfileZoomPresenter.present(profileVC, userId: detail.authorId, from: self) { [weak self] in
            self?.authorAvatar
        }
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

    /// Scrolls the active artwork media scroll view so page `index` is visibly framed on screen
    /// when returning from full-screen zoom after swiping to a different page.
    func scrollToMediaPage(at index: Int, animated: Bool) {
        guard renderedPages.indices.contains(index) else { return }
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        activeScroll.layoutIfNeeded()
        guard activeScroll.bounds.height > 20 else { return }

        let pageFrame: CGRect
        if let host = virtualizedPagesHost, let localFrame = host.frameForPage(at: index) {
            pageFrame = host.convert(localFrame, to: activeScroll)
        } else if let container = pageContainers[index] {
            let hostView = (index == renderedPages.count - 1) ? (container.superview ?? container) : container
            pageFrame = hostView.convert(hostView.bounds, to: activeScroll)
        } else {
            return
        }
        guard pageFrame.height > 1 else { return }

        let visibleRect = CGRect(origin: activeScroll.contentOffset, size: activeScroll.bounds.size)
        let intersection = visibleRect.intersection(pageFrame)
        let minVisibleNeeded = min(pageFrame.height, visibleRect.height) * 0.55

        if intersection.isNull || intersection.height < minVisibleNeeded {
            let minOffsetY = -activeScroll.contentInset.top
            let maxOffsetY = max(
                minOffsetY,
                activeScroll.contentSize.height - activeScroll.bounds.height + activeScroll.contentInset.bottom
            )
            let desiredY: CGFloat
            if pageFrame.height < activeScroll.bounds.height {
                desiredY = pageFrame.midY - activeScroll.bounds.height * 0.5
            } else {
                desiredY = pageFrame.minY
            }
            let clampedY = min(max(minOffsetY, desiredY), maxOffsetY)
            activeScroll.setContentOffset(CGPoint(x: 0, y: clampedY), animated: animated)
        }

        updateVisibleMediaPages(force: true)
        updateJumpButtonState(animated: false)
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
        // Release Detail's 72MB Ugoira decoded frame cache while Zoom owns playback so
        // peak memory never doubles (Zoom will re-use the already-extracted disk frames).
        ugoiraPlayer?.handleMemoryWarning()
        let viewer = ArtworkZoomViewController(
            pages: detail.pages,
            initialIndex: safeIndex,
            isBookmarked: detail.isBookmarked,
            preferOriginal: zoomOriginal,
            hideHDToggle: zoomOriginal || detail.isUgoira,
            artworkID: artworkID,
            isUgoira: detail.isUgoira,
            isManga: isMangaArtwork,
            translationContext: currentTranslationContext,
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
                onPrivateBookmark: { [weak self] in
                    self?.setBookmarked(true, isPrivate: true, showPrivateTip: true)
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
        activeZoomViewer = viewer
        // Do not call `scrollToMediaPage` while the full-screen viewer completely occludes Detail:
        // `resolveZoomSourceView` below scrolls and seeds the target image right when dismissal begins,
        // preventing occluded Detail decodes from starving the visible Zoom viewer's 3-slot decode queue.
        viewer.modalPresentationStyle = .fullScreen
        let resolveZoomSourceView: () -> UIView? = { [weak self, weak viewerRef, weak tappedContainer] in
            guard let self else { return tappedContainer }
            let rawIdx = viewerRef?.currentPageIndex ?? safeIndex
            let targetIndex = min(max(0, rawIdx), max(0, self.renderedPages.count - 1))
            self.scrollToMediaPage(at: targetIndex, animated: false)
            self.recordMangaContinueReadingIfEligible(pageIndex: targetIndex)

            if let iv = self.mediaPageImageView(at: targetIndex) {
                if iv.image == nil {
                    let page = self.renderedPages.indices.contains(targetIndex) ? self.renderedPages[targetIndex] : nil
                    let seed = viewerRef?.currentDisplayedImage
                        ?? page.flatMap {
                            NativeArtworkImageLoader.shared.cachedBestAvailableImage(path: $0.previewPath, url: $0.previewUrl)
                                ?? NativeArtworkImageLoader.shared.cachedBestAvailableImage(path: $0.originalPath, url: $0.originalUrl)
                        }
                    if let seed {
                        iv.image = seed
                        iv.alpha = 1
                        self.pageContainers[targetIndex]?.backgroundColor = .clear
                    }
                }
                if iv.image != nil && iv.alpha > 0.1 {
                    return iv
                }
                if let container = self.pageContainers[targetIndex] {
                    return container
                }
            }
            if let tappedContainer, !tappedContainer.isHidden, tappedContainer.window != nil {
                return tappedContainer
            }
            return nil
        }
        viewer.zoomSourceViewProvider = resolveZoomSourceView
        let zoomOptions = viewer.makeZoomOptions()
        viewer.preferredTransition = .zoom(options: zoomOptions) { _ in
            resolveZoomSourceView()
        }
        present(viewer, animated: true)
    }

    // MARK: - Scroll Auto-Hide Bottom Bar, Quick Jump & Related Pagination

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === phoneScrollView {
            updateJumpButtonState(animated: true)
            updateVisibleMediaPages(force: false)
            recordMangaContinueReadingIfEligible()
            updateVisibleRelatedCards(force: false)
            checkRelatedFillAndPagination()
        } else if scrollView === padLeftScroll {
            updateVisibleMediaPages(force: false)
            recordMangaContinueReadingIfEligible()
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

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if scrollView === phoneScrollView || scrollView === padLeftScroll {
            quickJumpFinishWorkItem?.cancel()
            quickJumpFinishWorkItem = nil
            isJumpingToDetails = false
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        handleScrollDidSettle(scrollView)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard !decelerate else { return }
        handleScrollDidSettle(scrollView)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        handleScrollDidSettle(scrollView)
    }

    private func handleScrollDidSettle(_ scrollView: UIScrollView) {
        if scrollView === phoneScrollView || scrollView === padLeftScroll {
            quickJumpFinishWorkItem?.cancel()
            quickJumpFinishWorkItem = nil
            isJumpingToDetails = false
            if isTwoColumnActive || !wasInDetailsZone {
                updateVisibleMediaPages(force: true)
            }
        }
        if scrollView === phoneScrollView || scrollView === padRightScroll {
            updateVisibleRelatedCards(force: true)
        }
    }

    // MARK: - Rich Caption HTML Rendering & Native Pixiv Link Routing

    private static let captionLinkDetector: NSDataDetector? = try? NSDataDetector(
        types: NSTextCheckingResult.CheckingType.link.rawValue
    )

    func textView(
        _ textView: UITextView,
        primaryActionFor textItem: UITextItem,
        defaultAction: UIAction
    ) -> UIAction? {
        if case let .link(url) = textItem.content {
            return UIAction { [weak self] _ in
                self?.handleCaptionLinkTap(url)
            }
        }
        return defaultAction
    }

    private func handleCaptionLinkTap(_ rawURL: URL) {
        let resolvedURL = Self.unwrapPixivJumpURL(rawURL) ?? rawURL
        if let target = PixivLinkParser.parse(url: resolvedURL) {
            PixAPHaptics.selection()
            switch target {
            case .artwork(let id):
                guard id > 0, id != artworkID else { return }
                DeepLinkRouter.route(target)
            case .user(let id):
                guard id > 0 else { return }
                if id == detail.authorId {
                    handleOpenAuthor()
                } else {
                    DeepLinkRouter.route(target)
                }
            case .illustSeries(_, let seriesId):
                guard seriesId > 0 else { return }
                openSeriesDetail(seriesId: seriesId, title: "系列 #\(seriesId)")
            case .tag(let name):
                navigateToTagSearch(name)
            case .novel, .novelSeries, .spotlight:
                DeepLinkRouter.route(target)
            }
            return
        }

        let host = resolvedURL.host?.lowercased() ?? ""
        if host == "pixiv.me" || host == "www.pixiv.me" {
            PixAPHaptics.selection()
            _ = DeepLinkRouter.handle(url: resolvedURL)
            return
        }

        let scheme = resolvedURL.scheme?.lowercased() ?? ""
        if (scheme == "http" || scheme == "https"), !host.isEmpty {
            PixAPHaptics.selection()
            PixAPPlatformCapabilities.openWebURL(resolvedURL, from: self)
        }
    }

    private static func unwrapPixivJumpURL(_ url: URL) -> URL? {
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()
        let isPixivJump = (host.isEmpty || host == "pixiv.net" || host.hasSuffix(".pixiv.net"))
            && path.hasSuffix("/jump.php")
        guard isPixivJump, let rawQuery = url.query, !rawQuery.isEmpty else {
            return nil
        }
        let candidateRaw: String
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let explicitUrl = comps.queryItems?.first(where: { $0.name.lowercased() == "url" })?.value,
           !explicitUrl.isEmpty {
            candidateRaw = explicitUrl
        } else {
            candidateRaw = rawQuery.removingPercentEncoding ?? rawQuery
        }
        guard let decoded = URL(string: candidateRaw),
              let scheme = decoded.scheme?.lowercased(),
              (scheme == "http" || scheme == "https") else {
            return nil
        }
        return decoded
    }

    private static func resolveSafeCaptionURL(from href: String) -> URL? {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidateURL: URL?
        if trimmed.hasPrefix("/") {
            candidateURL = URL(string: "https://www.pixiv.net\(trimmed)")
        } else {
            candidateURL = URL(string: trimmed)
        }
        guard let url = candidateURL else { return nil }
        let unwrapped = unwrapPixivJumpURL(url) ?? url
        guard let scheme = unwrapped.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "pixiv" || scheme == "pixez" else {
            return nil
        }
        return unwrapped
    }

    func plainCaptionText(from html: String) -> String {
        guard !html.isEmpty else { return "" }
        let root = SimpleHTMLParser.parse(html)
        return root.textContent
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func buildPlainTextCaptionAttributedString(from text: String) -> NSAttributedString {
        let bodyFont = UIFont.preferredFont(forTextStyle: .body)
        let mutable = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: bodyFont,
                .foregroundColor: UIColor.label,
            ]
        )
        applyAutoDetectedLinks(to: mutable)
        return mutable
    }

    func buildRichCaptionAttributedString(fromHTML html: String) -> NSAttributedString {
        let bodyFont = UIFont.preferredFont(forTextStyle: .body)
        let boldDesc = bodyFont.fontDescriptor.withSymbolicTraits(.traitBold)
        let boldFont = boldDesc.map { UIFont(descriptor: $0, size: bodyFont.pointSize) } ?? bodyFont
        let italicDesc = bodyFont.fontDescriptor.withSymbolicTraits(.traitItalic)
        let italicFont = italicDesc.map { UIFont(descriptor: $0, size: bodyFont.pointSize) } ?? bodyFont

        let root = SimpleHTMLParser.parse(html)
        let mutable = NSMutableAttributedString()

        func appendNode(_ node: HTMLNode, activeLink: URL?, isBold: Bool, isItalic: Bool) {
            if node.isText {
                guard let raw = node.text, !raw.isEmpty else { return }
                let text = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: isBold ? boldFont : (isItalic ? italicFont : bodyFont),
                    .foregroundColor: UIColor.label,
                ]
                if let activeLink {
                    attrs[.link] = activeLink
                }
                mutable.append(NSAttributedString(string: text, attributes: attrs))
                return
            }

            if node.tag == "br" {
                mutable.append(NSAttributedString(string: "\n", attributes: [
                    .font: bodyFont,
                    .foregroundColor: UIColor.label,
                ]))
                return
            }

            var nextLink = activeLink
            if node.tag == "a", let href = node.attr("href") {
                nextLink = Self.resolveSafeCaptionURL(from: href) ?? activeLink
            }
            let nextBold = isBold || node.tag == "strong" || node.tag == "b"
            let nextItalic = isItalic || node.tag == "em" || node.tag == "i"

            for child in node.children {
                appendNode(child, activeLink: nextLink, isBold: nextBold, isItalic: nextItalic)
            }
        }

        appendNode(root, activeLink: nil, isBold: false, isItalic: false)

        // Trim leading/trailing whitespace & newlines while preserving all internal links.
        let fullStr = mutable.string as NSString
        var start = 0
        var end = fullStr.length
        let ws = CharacterSet.whitespacesAndNewlines
        while start < end,
              let scalar = UnicodeScalar(fullStr.character(at: start)),
              ws.contains(scalar) {
            start += 1
        }
        while end > start,
              let scalar = UnicodeScalar(fullStr.character(at: end - 1)),
              ws.contains(scalar) {
            end -= 1
        }
        let trimmed: NSMutableAttributedString
        if start > 0 || end < fullStr.length {
            trimmed = NSMutableAttributedString(
                attributedString: mutable.attributedSubstring(from: NSRange(location: start, length: max(0, end - start)))
            )
        } else {
            trimmed = mutable
        }

        applyAutoDetectedLinks(to: trimmed)
        return trimmed
    }

    private func applyAutoDetectedLinks(to attributed: NSMutableAttributedString) {
        guard attributed.length > 0, let detector = Self.captionLinkDetector else { return }
        let fullRange = NSRange(location: 0, length: attributed.length)
        let matches = detector.matches(in: attributed.string, options: [], range: fullRange)
        for match in matches {
            guard let url = match.url,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" || scheme == "pixiv" || scheme == "pixez" else {
                continue
            }
            var hasExistingLink = false
            attributed.enumerateAttribute(.link, in: match.range, options: []) { value, _, stop in
                if value != nil {
                    hasExistingLink = true
                    stop.pointee = true
                }
            }
            if !hasExistingLink {
                let resolved = Self.unwrapPixivJumpURL(url) ?? url
                attributed.addAttribute(.link, value: resolved, range: match.range)
            }
        }
    }
}

/// Captures originating runtime, account scope, clear epoch, and per-work deletion version
/// when an artwork detail opens so delayed async writes never leak across accounts/DemoMode
/// or resurrect cleared history.
struct MangaProgressOriginContext {
    weak var runtime: PixAPRuntime?
    let scope: AuthSessionManager.ActiveAccountScopeSnapshot
    let clearEpoch: UInt64
    let deletionVersion: UInt64

    @MainActor
    static func capture(illustId: Int) -> MangaProgressOriginContext {
        let rt = PixAPRuntime.shared
        let scope = rt.auth.activeScopeSnapshot
        return MangaProgressOriginContext(
            runtime: rt,
            scope: scope,
            clearEpoch: rt.mangaContinueReadingStore.currentClearEpoch(for: scope),
            deletionVersion: rt.mangaContinueReadingStore.currentDeletionVersion(illustId: illustId, for: scope)
        )
    }
}

// MARK: - 3.0 Manga Continue Reading Progress & Resume Handoff

extension ArtworkDetailViewController {
    /// Jumps straight to the saved continue-reading page once full manga pages have finished laying out.
    func applyPendingMangaResumePageIfNeeded() {
        guard initialMangaPageIndex > 0,
              !didApplyInitialMangaPageJump,
              didCompleteDetailFetch,
              renderedPages.indices.contains(initialMangaPageIndex) else {
            return
        }
        didApplyInitialMangaPageJump = true
        let targetPage = initialMangaPageIndex
        DispatchQueue.main.async { [weak self] in
            guard let self, self.renderedPages.indices.contains(targetPage) else { return }
            self.scrollToMediaPage(at: targetPage, animated: false)
            self.recordMangaContinueReadingIfEligible(pageIndex: targetPage)
        }
    }

    /// Records real manga reading progress (including series info and full content-filter metadata)
    /// into `MangaContinueReadingStore` across every entry point (Home, Ranking, Feed, Search, Bookmarks).
    func recordMangaContinueReadingIfEligible(pageIndex explicitPage: Int? = nil) {
        let rt = PixAPRuntime.shared
        guard mangaProgressOrigin.runtime === rt else { return }
        let liveScope = rt.auth.activeScopeSnapshot
        guard liveScope.matchesActiveSession(mangaProgressOrigin.scope),
              rt.isDemoMode == mangaProgressOrigin.scope.isDemoMode else {
            return
        }

        let seriesId = (detail.seriesId ?? 0) > 0 ? detail.seriesId : nil
        let isEligibleMedia = isMangaArtwork || seriesId != nil
        guard isEligibleMedia else { return }

        let totalPages = max(
            renderedPages.count,
            detail.expectedPageCount ?? initialCard.pageCount,
            1
        )
        guard seriesId != nil || totalPages >= MangaContinueReadingStore.minimumStandalonePageCount else {
            return
        }
        // Wait for authoritative detail fetch before persisting progress so seriesId/tags/xRestrict
        // are complete and we don't prematurely mark a 1-page placeholder as finished.
        guard didCompleteDetailFetch else { return }

        let rawPage = explicitPage ?? currentVisibleMediaPageIndex()
        let clampedPage = min(max(0, rawPage), totalPages - 1)
        let coverCandidates: [String?] = [
            detail.pages.first?.canonicalPreviewUrl,
            detail.pages.first?.previewUrl,
            detail.pages.first?.lowPreviewUrl,
            detail.pages.first?.originalUrl,
            initialCard.imageUrl,
            initialCard.imagePath,
            detail.pages.first?.previewPath,
        ]
        let canonicalCoverURL = coverCandidates.compactMap { $0 }.first { ref in
            !ref.isEmpty && !ref.hasPrefix("/")
        }
        if lastRecordedMangaProgressPage == clampedPage {
            if let canonicalCoverURL {
                rt.mangaContinueReadingStore.updateCoverURL(canonicalCoverURL, forIllustId: artworkID, liveScope: liveScope)
            }
            return
        }
        lastRecordedMangaProgressPage = clampedPage

        let tagNames = detail.tags.isEmpty ? initialCard.tags : detail.tags.map(\.name)
        let isR18G = initialCard.effectiveIsR18G || ArtworkCardItem.inferIsR18G(isR18G: false, tags: tagNames)
        let isNsfw = detail.isNsfw || initialCard.effectiveIsR18 || isR18G
        let isSpoiler = initialCard.effectiveIsSpoiler || ArtworkCardItem.inferIsSpoiler(isSpoiler: false, tags: tagNames)
        let isAI = detail.isAI || initialCard.isAI
        let coverURL = canonicalCoverURL ?? coverCandidates.compactMap { $0 }.first(where: { !$0.isEmpty })

        let entry = MangaContinueReadingStore.Entry(
            illustId: artworkID,
            seriesId: seriesId,
            seriesTitle: detail.seriesTitle,
            title: detail.title.isEmpty ? initialCard.title : detail.title,
            authorId: detail.authorId > 0 ? detail.authorId : initialCard.authorId,
            authorName: detail.authorName.isEmpty ? initialCard.authorName : detail.authorName,
            coverURL: coverURL,
            pageIndex: clampedPage,
            pageCount: totalPages,
            isNsfw: isNsfw,
            isR18G: isR18G,
            isSpoiler: isSpoiler,
            isAI: isAI,
            tags: tagNames,
            hasContentMetadata: true
        )
        rt.mangaContinueReadingStore.record(
            entry,
            liveScope: liveScope,
            expectedScope: mangaProgressOrigin.scope,
            expectedClearEpoch: mangaProgressOrigin.clearEpoch,
            expectedDeletionVersion: mangaProgressOrigin.deletionVersion
        )
    }
}
