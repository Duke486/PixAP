import PixAPCore
import SafariServices
import UIKit

/// Native Apple-first Artist Profile screen (`UsersPage` replacement).
///
/// - Renders `ProfileHeaderCell` immediately on Frame 0 (`0ms`) using initial
///   metadata passed from the caller so opening an artist profile NEVER stalls
///   on a blank screen (#13).
/// - 4-tab single-layer `LiquidGlassSegmentedControl`: 插画 / 漫画 / 小说 / 收藏 (zero secondary nested capsules).
/// - Artist details sit as a compact caption entry inside the author info card (and top-right menu)
///   and open in a native Liquid Glass modal sheet (`ProfileDetailSheetViewController`).
/// - Bookmarks tab hosts a floating bottom Liquid Glass bar (`公开 / 非公开` + `标签`) that hides
///   while scrolling up and reveals on slight downward scroll or at the top.
/// - Full pagination across illusts, manga, novels, and bookmarks,
///   plus `requestMoreArtworksForPager()` for seamless paging inside `ArtworkPagerViewController`.
/// - On iPad, constrains the cover banner and artist header to a centered `maxWidth = 720pt` column (#17).
final class UserProfileViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding {

    private enum Section: Int, CaseIterable {
        case header
        case content
    }

    // 用户决策：画师个人主页主 Tab 固定为「插画 / 漫画 / 小说 / 收藏」，消除插画、漫画、小说界面的二次嵌套胶囊。
    private enum PrimaryTab: Int, CaseIterable {
        case illust = 0
        case manga = 1
        case novels = 2
        case bookmarks = 3

        static func titles(language: AppLanguage) -> [String] {
            [
                PixAPL10n.text("illust", language: language, fallback: "插画"),
                PixAPL10n.text("manga", language: language, fallback: "漫画"),
                PixAPL10n.text("novel", language: language, fallback: "小说"),
                PixAPL10n.text("bookmark", language: language, fallback: "收藏"),
            ]
        }
    }

    private let userId: Int
    /// Work-type context from which the user navigated to this profile (nil when no work-type context).
    private let entrySourceMode: SubscriptionListMode?
    let waterfallLayout = WaterfallLayout()
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private let refreshControl = UIRefreshControl()
    private let errorStateView = NativeErrorStateView()
    private let contentEmptyLabel = UILabel()
    private let contentLoadingIndicator = UIActivityIndicatorView(style: .medium)
    private let contentErrorStack = UIStackView()
    private let contentErrorLabel = UILabel()
    private let contentErrorRetryButton = UIButton(type: .system)
    private var contentEmptyTopConstraint: NSLayoutConstraint?
    private var contentLoadingTopConstraint: NSLayoutConstraint?
    private var contentErrorTopConstraint: NSLayoutConstraint?
    private var tabErrors: [Int: String] = [:]

    // Floating top bar (2 uniform 44x44 circular Liquid Glass buttons: back + more; 用户决策移除独立分享圆形按钮)
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)

    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let pinnedSegmented = LiquidGlassSegmentedControl(
        items: PrimaryTab.titles(language: PixAPRuntime.shared.settings.language)
    )
    private var isShowingPinnedSegmented = false
    private var isNarrowTopBarLayout = false

    // 用户决策：收藏界面的「公开 / 非公开」直达胶囊（及收藏标签筛选）以底部悬浮液态玻璃条呈现，
    // 上滑浏览时消失，一旦轻微下滑、位于顶部或回到顶部时重新展示。
    private let bookmarkFloatingBar = UIStackView()
    private let bookmarkRestrictControl = LiquidGlassSegmentedControl(items: [
        PixAPL10n.text("public", language: PixAPRuntime.shared.settings.language, fallback: "公开"),
        PixAPL10n.text("filter_private", language: PixAPRuntime.shared.settings.language, fallback: "私密"),
    ])
    private let bookmarkTagButton = UIButton(type: .system)
    private var bookmarkFloatingBarHidden = false
    private var lastScrollY: CGFloat = 0
    private var bookmarkScrollAnchorY: CGFloat = 0
    private var bookmarkScrollDirection: Int = 0

    private var profile: UserProfileSnapshot
    private var profileGeneration = 0
    private var followGeneration: UInt64 = 0
    private var hasLoadedProfile = false
    private var primaryTab = 0 // 0: illust, 1: manga, 2: novels, 3: bookmarks
    private var bookmarkRestrictIndex = 0 // 0: public, 1: private

    // Illusts state & pagination
    private var illustItems: [ArtworkCardItem] = []
    private var illustNextUrl: String?
    private var isLoadingMoreIllusts = false
    private var illustsLoaded = false
    private var illustsGeneration = 0

    // Manga state & pagination
    private var mangaItems: [ArtworkCardItem] = []
    private var mangaNextUrl: String?
    private var isLoadingMoreManga = false
    private var mangaLoaded = false
    private var mangaGeneration = 0

    // Bookmarks state, tag filter & pagination
    private var bookmarkItems: [ArtworkCardItem] = []
    private var bookmarksNextUrl: String?
    private var isLoadingMoreBookmarks = false
    private var bookmarksLoaded = false
    private var bookmarksGeneration = 0
    private var bookmarkTags: [PixivBookmarkTag] = []
    private var selectedBookmarkTag: String?
    private var bookmarkTagsRestrictLoaded: String?

    // Novels state & pagination
    var novelsItems: [PixivNovel] = []
    private var novelsNextUrl: String?
    private var isLoadingMoreNovels = false
    private var novelsLoaded = false
    private var novelsGeneration = 0
    private let novelAIFilterTasks = SmartWorkAIFilterTaskBag()

    var config: FeedDisplayConfig
    private weak var activePager: ArtworkPagerViewController?
    private var directDownloadLongPressHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private weak var activeDetailSheet: ProfileDetailSheetViewController?
    private var translatedBio: String?
    private var showingOriginalBio = false
    private var bioTranslationHandle: TranslationHandle?
    private var lastTranslatedBioSource = ""
    private var bioTranslationCompleted = false

    private var activeArtworks: [ArtworkCardItem] {
        switch primaryTab {
        case PrimaryTab.illust.rawValue: return illustItems
        case PrimaryTab.manga.rawValue: return mangaItems
        case PrimaryTab.bookmarks.rawValue: return bookmarkItems
        default: return []
        }
    }

    init(
        userId: Int,
        initialName: String? = nil,
        initialAvatarPath: String? = nil,
        initialAvatarUrl: String? = nil,
        initialFollowed: Bool? = nil,
        entrySourceMode: SubscriptionListMode? = nil
    ) {
        self.userId = userId
        self.entrySourceMode = entrySourceMode
        let isPad = UIDevice.current.isPadOrMac
        let initialConfig = FeedDisplayConfig(
            columns: isPad ? 3 : 2,
            pureImageMode: false,
            showAIBadge: true,
            nsfwMode: PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
        )
        self.config = initialConfig
        let lang = PixAPRuntime.shared.settings.language
        let fallbackArtist = String(
            format: PixAPL10n.text("profile_default_artist_format", language: lang, fallback: "画师 #%d"),
            userId
        )
        let displayName = (initialName?.isEmpty == false) ? initialName! : fallbackArtist
        self.profile = UserProfileSnapshot(
            id: userId,
            name: displayName,
            account: "",
            avatarPath: initialAvatarPath,
            avatarUrl: initialAvatarUrl ?? "",
            bannerPath: nil,
            bannerUrl: nil,
            isFollowed: initialFollowed ?? false,
            isMe: false,
            comment: "",
            webpage: nil,
            twitterUrl: nil,
            region: nil,
            totalFollowUsers: 0,
            totalIllusts: 0,
            totalManga: 0,
            totalNovels: 0,
            config: initialConfig,
            works: [],
            worksNextUrl: nil,
            bookmarks: nil,
            bookmarksNextUrl: nil
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        bioTranslationHandle?.cancel()
        novelAIFilterTasks.cancelAll()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        buildCollectionView()
        buildStatusViews()
        buildFloatingTopBar()
        buildBookmarkFloatingBar()
        updateCollectionBottomInset()
        configureEdgeSwipeBack()

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.waterfallLayout.invalidateLayout()
            self.collectionView.reloadData()
            self.updateStatusViewsPosition()
        }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapSettingsDidChange, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleIllustBookmarkDidChange(_:)))
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)
        directDownloadLongPressHandler = ArtworkCardDirectDownloadLongPressHandler(collectionView: collectionView) { [weak self] indexPath in
            guard let self, Section(rawValue: indexPath.section) == .content, self.primaryTab != PrimaryTab.novels.rawValue else { return nil }
            let items = self.activeArtworks
            return items.indices.contains(indexPath.item) ? items[indexPath.item] : nil
        }
        // 用户决策：画师主页 1 级细分页（插画 / 漫画 / 小说 / 收藏）默认支持左右滑动切换，不切换收藏底部 2 级公开/非公开筛选。
        subTabSwipeCoordinator = SubTabHorizontalSwipeCoordinator(
            hostView: view,
            isEnabled: { [weak self] in self.map { $0.navigationController?.isPerformingEdgeSwipeBack != true && !$0.isPerformingEdgeSwipeBack } ?? false },
            canStep: { [weak self] delta in self.map { PrimaryTab(rawValue: $0.primaryTab + delta) != nil } ?? false },
            onStep: { [weak self] delta in
                guard let self, PrimaryTab(rawValue: self.primaryTab + delta) != nil else { return }
                self.switchPrimaryTab(to: self.primaryTab + delta)
            },
            contentViewProvider: { [weak self] in self?.collectionView },
            contentElementsProvider: { [weak self] in self.map { vc in vc.collectionView.indexPathsForVisibleItems.filter { $0.section == Section.content.rawValue }.compactMap { vc.collectionView.cellForItem(at: $0) } } ?? [] },
            companionViewsProvider: { [weak self] in self.map { [$0.contentLoadingIndicator, $0.contentEmptyLabel] } ?? [] },
            snapshotClipMinYProvider: { [weak self] in
                guard let self, let hdr = self.collectionView.cellForItem(at: IndexPath(item: 0, section: Section.header.rawValue)) else { return 0 }
                return max(0, hdr.frame.maxY - self.collectionView.contentOffset.y)
            },
            segmentedControlsProvider: { [weak self] in
                guard let self else { return [] }
                var controls = [self.pinnedSegmented]
                if let hdr = self.collectionView.cellForItem(at: IndexPath(item: 0, section: Section.header.rawValue)) as? ProfileHeaderCell { controls.append(hdr.swipeSegmentedControl) }
                return controls
            }
        )

        fetchProfile()
    }

    private var pendingCoreRefetch = false

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        configureEdgeSwipeBack()
        triggerBioTranslationIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        configureEdgeSwipeBack()
        if pendingCoreRefetch {
            pendingCoreRefetch = false
            let lang = PixAPRuntime.shared.settings.language
            pinnedSegmented.configure(titles: PrimaryTab.titles(language: lang), selectedIndex: primaryTab)
            updateBookmarkFloatingBarContent()
            rebuildMoreMenu()
            refetchProfileAndActiveTab()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyWaterfallHorizontalInsets()
        updateTopBarLayoutForCurrentWidth()
        updateStatusViewsPosition()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyWaterfallHorizontalInsets()
        updateCollectionBottomInset()
        updateStatusViewsPosition()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artworkPrefetcher?.cancelAll()
        if bioTranslationHandle != nil {
            bioTranslationHandle?.cancel()
            bioTranslationHandle = nil
            if translatedBio == nil || !bioTranslationCompleted {
                lastTranslatedBioSource = ""
                bioTranslationCompleted = false
            }
        }
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.contains(.language) {
                bioTranslationHandle?.cancel()
                bioTranslationHandle = nil
                bioTranslationCompleted = false
                lastTranslatedBioSource = ""
                translatedBio = nil
            }
            if category.contains(.other) || category.contains(.language) {
                rebuildMoreMenu()
                reconfigureVisibleHeaderCell()
            }
            if category.requiresLayoutRefresh && !category.requiresFeedRefetch {
                config = NativeCoreService.shared.currentDisplayConfig()
                waterfallLayout.defaultColumns = max(1, config.columns)
                waterfallLayout.invalidateLayout()
                collectionView.reloadData()
                return
            }
            guard category.requiresFeedRefetch else { return }
        }
        invalidateAllTabsForCoreRefetch()
        let lang = PixAPRuntime.shared.settings.language
        pinnedSegmented.configure(titles: PrimaryTab.titles(language: lang), selectedIndex: primaryTab)
        updateBookmarkFloatingBarContent()
        rebuildMoreMenu()
        if isPixAPActivelyVisible {
            pendingCoreRefetch = false
            refetchProfileAndActiveTab()
        } else {
            pendingCoreRefetch = true
        }
    }

    private func invalidateAllTabsForCoreRefetch() {
        illustsGeneration += 1
        isLoadingMoreIllusts = false
        illustsLoaded = false

        mangaGeneration += 1
        isLoadingMoreManga = false
        mangaLoaded = false

        novelsGeneration += 1
        isLoadingMoreNovels = false
        novelsLoaded = false

        bookmarksGeneration += 1
        isLoadingMoreBookmarks = false
        bookmarksLoaded = false
        tabErrors.removeAll()
    }

    private func refetchProfileAndActiveTab() {
        fetchProfile()
        switch primaryTab {
        case PrimaryTab.manga.rawValue:
            fetchWorks(isManga: true, reset: true)
        case PrimaryTab.novels.rawValue:
            fetchNovels(reset: true)
        case PrimaryTab.bookmarks.rawValue:
            // fetchProfile() already passes includeBookmarks: true on .bookmarks,
            // so avoid launching a duplicate bookmarks request.
            fetchBookmarkTagsIfNeeded()
        default:
            break
        }
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        bioTranslationHandle?.cancel()
        bioTranslationHandle = nil
        bioTranslationCompleted = false
        lastTranslatedBioSource = ""
        translatedBio = nil
        activeDetailSheet?.updateProfile(
            profile,
            translatedBio: nil,
            showingOriginal: showingOriginalBio,
            animated: false
        )
        if TranslationService.shared.canTranslate && view.window != nil {
            triggerBioTranslationIfNeeded()
        }
        collectionView.reloadData()
    }

    var isScrolledToTopForZoomDismiss: Bool { !isViewLoaded || collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 2 }

    private func configureEdgeSwipeBack() {
        if let nav = navigationController {
            nav.setNavigationBarHidden(true, animated: false)
            nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: nav.preferredTransition == nil && preferredTransition == nil)
        } else if preferredTransition == nil { enableModalEdgeSwipeBack() }
    }

    private func buildCollectionView() {
        let pad = UIDevice.current.isPadOrMac
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = pad ? 3 : 2
        waterfallLayout.columnSpacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        waterfallLayout.rowSpacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: pad)
        waterfallLayout.sectionInsets = UIEdgeInsets(top: 0, left: side, bottom: 14, right: side)
        applyWaterfallHorizontalInsets()

        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.selfSizingInvalidation = .disabled
        collectionView.dataSource = self
        collectionView.delegate = self
        let prefetcher = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] indexPath in
                guard let self, indexPath.section == 1, self.primaryTab != 2 else { return nil }
                let list = self.activeArtworks
                return list.indices.contains(indexPath.item) ? list[indexPath.item] : nil
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        artworkPrefetcher = prefetcher
        collectionView.prefetchDataSource = prefetcher

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        collectionView.register(ProfileHeaderCell.self, forCellWithReuseIdentifier: ProfileHeaderCell.reuseIdentifier)
        collectionView.register(ProfileNovelCell.self, forCellWithReuseIdentifier: ProfileNovelCell.reuseIdentifier)
        collectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        view.addSubview(collectionView)
    }

    private func applyWaterfallHorizontalInsets() {
        guard isViewLoaded else { return }
        let pad = UIDevice.current.isPadOrMac
        // 用户决策：iPad 横屏模式下画师主页左右保留舒适呼吸留白，避免作品流直接撑满超宽屏幕。
        let isPadLandscape = pad && view.bounds.width >= 960 && view.bounds.width > view.bounds.height
        let side: CGFloat = isPadLandscape
            ? max(44, min(92, floor((view.bounds.width - 1080) / 2)))
            : PixAPLayoutTokens.pageSideInset(isPadLayout: pad)
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        let safe = view.safeAreaInsets
        let targetInsets = UIEdgeInsets(
            top: 0,
            left: side + safe.left,
            bottom: 14,
            right: side + safe.right
        )
        let containerSize = (view.bounds.width > 1 && view.bounds.height > 1) ? view.bounds.size : view.window?.bounds.size
        let liveCols = max(1, NativeCoreService.shared.currentDisplayConfig(containerSize: containerSize).columns)
        if waterfallLayout.sectionInsets != targetInsets
            || waterfallLayout.columnSpacing != spacing
            || waterfallLayout.rowSpacing != spacing
            || waterfallLayout.defaultColumns != liveCols {
            waterfallLayout.sectionInsets = targetInsets
            waterfallLayout.columnSpacing = spacing
            waterfallLayout.rowSpacing = spacing
            waterfallLayout.defaultColumns = liveCols
            config = FeedDisplayConfig(
                columns: liveCols,
                pureImageMode: config.pureImageMode,
                showAIBadge: config.showAIBadge,
                nsfwMode: config.nsfwMode
            )
            waterfallLayout.invalidateLayout()
        }
        collectionView.verticalScrollIndicatorInsets.left = safe.left
        collectionView.verticalScrollIndicatorInsets.right = safe.right
    }

    private func updateCollectionBottomInset() {
        let base: CGFloat = primaryTab == PrimaryTab.bookmarks.rawValue ? 68 : 16
        let bottomInset = base + view.safeAreaInsets.bottom
        if abs(collectionView.contentInset.bottom - bottomInset) > 0.5 {
            collectionView.contentInset.bottom = bottomInset
            collectionView.verticalScrollIndicatorInsets.bottom = bottomInset
        }
    }

    private var currentHeaderHeight: CGFloat {
        let availableWidth = max(
            0,
            collectionView.bounds.width - waterfallLayout.sectionInsets.left - waterfallLayout.sectionInsets.right
        )
        return ProfileHeaderCell.preferredHeight(forWidth: availableWidth)
    }

    private func updateStatusViewsPosition() {
        guard isViewLoaded, view.bounds.height > 0,
              !contentEmptyLabel.isHidden || contentLoadingIndicator.isAnimating || !contentErrorStack.isHidden else { return }
        let isBookmarks = primaryTab == PrimaryTab.bookmarks.rawValue
        let headerBottom = currentHeaderHeight - collectionView.contentOffset.y
        let minY = view.safeAreaInsets.top + 60
        let visibleBottom = view.bounds.height - view.safeAreaInsets.bottom - (isBookmarks && !bookmarkFloatingBarHidden ? 64 : 16)
        let maxY = max(minY, visibleBottom - 24)
        let visibleTop = max(minY, headerBottom)
        let rawCenterY = (visibleTop + visibleBottom) * 0.5
        let clampedY = min(max(rawCenterY, minY), maxY)
        if abs((contentEmptyTopConstraint?.constant ?? -1) - clampedY) > 0.5 {
            contentEmptyTopConstraint?.constant = clampedY
            contentLoadingTopConstraint?.constant = clampedY
            contentErrorTopConstraint?.constant = clampedY
        }
    }

    private func buildStatusViews() {
        contentEmptyLabel.font = .preferredFont(forTextStyle: .callout)
        contentEmptyLabel.textColor = .secondaryLabel
        contentEmptyLabel.textAlignment = .center
        contentEmptyLabel.numberOfLines = 0
        contentEmptyLabel.isHidden = true
        contentEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentEmptyLabel)

        contentLoadingIndicator.hidesWhenStopped = true
        contentLoadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentLoadingIndicator)

        let errorIcon = UIImageView(
            image: UIImage(
                systemName: "wifi.exclamationmark",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .medium)
            )
        )
        errorIcon.tintColor = .secondaryLabel
        errorIcon.contentMode = .scaleAspectFit

        contentErrorLabel.font = .systemFont(ofSize: 13.5)
        contentErrorLabel.textColor = .secondaryLabel
        contentErrorLabel.textAlignment = .center
        contentErrorLabel.numberOfLines = 3

        var retryCfg = UIButton.Configuration.prominentGlass()
        retryCfg.cornerStyle = .capsule
        retryCfg.image = UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        retryCfg.imagePadding = 6
        retryCfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18)
        let lang = PixAPRuntime.shared.settings.language
        retryCfg.title = PixAPL10n.text("retry", language: lang, fallback: "重试")
        contentErrorRetryButton.configuration = retryCfg
        contentErrorRetryButton.addTarget(self, action: #selector(handleRetryCurrentContentTab), for: .touchUpInside)

        contentErrorStack.axis = .vertical
        contentErrorStack.alignment = .center
        contentErrorStack.spacing = 10
        contentErrorStack.isHidden = true
        contentErrorStack.translatesAutoresizingMaskIntoConstraints = false
        contentErrorStack.addArrangedSubview(errorIcon)
        contentErrorStack.addArrangedSubview(contentErrorLabel)
        contentErrorStack.setCustomSpacing(14, after: contentErrorLabel)
        contentErrorStack.addArrangedSubview(contentErrorRetryButton)
        view.addSubview(contentErrorStack)

        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        let initialCenterY: CGFloat = UIDevice.current.isPadOrMac ? 420 : 400
        let emptyTop = contentEmptyLabel.centerYAnchor.constraint(equalTo: view.topAnchor, constant: initialCenterY)
        let loadingTop = contentLoadingIndicator.centerYAnchor.constraint(equalTo: view.topAnchor, constant: initialCenterY)
        let errorTop = contentErrorStack.centerYAnchor.constraint(equalTo: view.topAnchor, constant: initialCenterY)
        contentEmptyTopConstraint = emptyTop
        contentLoadingTopConstraint = loadingTop
        contentErrorTopConstraint = errorTop
        NSLayoutConstraint.activate([
            contentEmptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyTop,
            contentEmptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            contentEmptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            contentLoadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingTop,

            contentErrorStack.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            errorTop,
            contentErrorStack.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            contentErrorStack.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),
            contentErrorStack.widthAnchor.constraint(lessThanOrEqualToConstant: 320),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    @objc private func handleRetryCurrentContentTab() {
        PixAPHaptics.impact(.light)
        switch primaryTab {
        case PrimaryTab.illust.rawValue:
            fetchWorks(isManga: false, reset: true)
        case PrimaryTab.manga.rawValue:
            fetchWorks(isManga: true, reset: true)
        case PrimaryTab.novels.rawValue:
            fetchNovels(reset: true)
        case PrimaryTab.bookmarks.rawValue:
            fetchBookmarks(reset: true)
        default:
            break
        }
    }

    private func buildFloatingTopBar() {
        let lang = PixAPRuntime.shared.settings.language
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        backButton.configurePixAPCircleGlass(
            symbol: "chevron.backward",
            label: PixAPL10n.text("back", language: lang, fallback: "返回")
        )
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)

        // 用户决策：移除右上角独立分享悬浮圆形按钮，分享收纳为右上角三点菜单第一项。
        moreButton.configurePixAPCircleGlass(
            symbol: "ellipsis",
            label: PixAPL10n.text("more", language: lang, fallback: "更多")
        )
        moreButton.showsMenuAsPrimaryAction = true
        rebuildMoreMenu()

        let initialNarrow = view.bounds.width > 0 ? (view.bounds.width < 440) : !UIDevice.current.isPadOrMac
        isNarrowTopBarLayout = initialNarrow
        pinnedSegmented.translatesAutoresizingMaskIntoConstraints = false
        pinnedSegmented.preferredControlHeight = PixAPLayoutTokens.segmentHeightStandalone
        pinnedSegmented.horizontalItemPadding = initialNarrow ? 6 : (UIDevice.current.isPadOrMac ? 12 : 9)
        let pinnedFontSize: CGFloat = initialNarrow ? 12.5 : 13
        pinnedSegmented.titleFont = .systemFont(ofSize: pinnedFontSize, weight: .medium)
        pinnedSegmented.selectedTitleFont = .systemFont(ofSize: pinnedFontSize, weight: .semibold)
        pinnedSegmented.apportionsSegmentWidthsByContent = true
        pinnedSegmented.selectedSegmentIndex = 0
        pinnedSegmented.alpha = 0
        pinnedSegmented.isHidden = true
        pinnedSegmented.isUserInteractionEnabled = false
        pinnedSegmented.addTarget(self, action: #selector(handlePinnedSegmentChanged), for: .valueChanged)

        topBar.addSubview(backButton)
        topBar.addSubview(pinnedSegmented)
        topBar.addSubview(moreButton)

        let safe = view.safeAreaLayoutGuide
        let pinnedCenterX = pinnedSegmented.centerXAnchor.constraint(equalTo: topBar.centerXAnchor)
        pinnedCenterX.priority = .defaultLow

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),
            backButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),

            moreButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            moreButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),
            moreButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeDetail),

            pinnedSegmented.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            pinnedSegmented.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 6),
            pinnedSegmented.trailingAnchor.constraint(lessThanOrEqualTo: moreButton.leadingAnchor, constant: -6),
            pinnedCenterX,
            pinnedSegmented.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightStandalone),
        ])
    }

    private func updateTopBarLayoutForCurrentWidth() {
        let width = view.bounds.width
        let narrow = width > 0 ? (width < 440) : !UIDevice.current.isPadOrMac
        let changed = narrow != isNarrowTopBarLayout
        isNarrowTopBarLayout = narrow

        let targetPadding: CGFloat = narrow ? 6 : (UIDevice.current.isPadOrMac ? 12 : 9)
        let targetFontSize: CGFloat = narrow ? 12.5 : 13
        if abs(pinnedSegmented.horizontalItemPadding - targetPadding) > 0.1 {
            pinnedSegmented.horizontalItemPadding = targetPadding
        }
        if abs(pinnedSegmented.titleFont.pointSize - targetFontSize) > 0.1 {
            pinnedSegmented.titleFont = .systemFont(ofSize: targetFontSize, weight: .medium)
            pinnedSegmented.selectedTitleFont = .systemFont(ofSize: targetFontSize, weight: .semibold)
        }

        if changed {
            applyPinnedBarVisualState(showPinned: isShowingPinnedSegmented, animated: false)
        }
    }

    private func updatePinnedBarForCurrentScroll(animated: Bool) {
        let y = collectionView.contentOffset.y
        let revealThreshold = max(245, currentHeaderHeight - 89)
        let shouldShowPinned = y > revealThreshold
        if shouldShowPinned != isShowingPinnedSegmented {
            applyPinnedBarVisualState(showPinned: shouldShowPinned, animated: animated)
        }
    }

    private func applyPinnedBarVisualState(showPinned: Bool, animated: Bool) {
        isShowingPinnedSegmented = showPinned
        collectionView.topEdgeEffect.style = .soft
        collectionView.topEdgeEffect.isHidden = !showPinned

        if showPinned {
            pinnedSegmented.isHidden = false
        }
        pinnedSegmented.isUserInteractionEnabled = showPinned

        let changes = {
            self.pinnedSegmented.alpha = showPinned ? 1 : 0
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                springDuration: 0.28,
                bounce: 0.1,
                initialSpringVelocity: 0,
                delay: 0,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: changes
            ) { _ in
                if !self.isShowingPinnedSegmented {
                    self.pinnedSegmented.isHidden = true
                }
            }
        } else {
            changes()
            pinnedSegmented.isHidden = !showPinned
        }
    }

    private func buildBookmarkFloatingBar() {
        bookmarkFloatingBar.axis = .horizontal
        bookmarkFloatingBar.alignment = .center
        bookmarkFloatingBar.spacing = 8
        bookmarkFloatingBar.translatesAutoresizingMaskIntoConstraints = false
        bookmarkFloatingBar.accessibilityIdentifier = "profile-bookmark-floating-bar"
        bookmarkFloatingBar.alpha = 0
        bookmarkFloatingBar.isHidden = true
        view.addSubview(bookmarkFloatingBar)

        // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，且公开/非公开切换固定为直达胶囊。
        bookmarkRestrictControl.preferredControlHeight = PixAPLayoutTokens.segmentHeightStandalone
        bookmarkRestrictControl.apportionsSegmentWidthsByContent = true
        bookmarkRestrictControl.horizontalItemPadding = 14
        bookmarkRestrictControl.titleFont = .systemFont(ofSize: 13.5, weight: .medium)
        bookmarkRestrictControl.selectedTitleFont = .systemFont(ofSize: 13.5, weight: .semibold)
        bookmarkRestrictControl.accessibilityIdentifier = "profile-bookmark-restrict-control"
        bookmarkRestrictControl.translatesAutoresizingMaskIntoConstraints = false
        bookmarkRestrictControl.addTarget(self, action: #selector(handleBookmarkRestrictChanged), for: .valueChanged)

        bookmarkTagButton.showsMenuAsPrimaryAction = true
        bookmarkTagButton.accessibilityIdentifier = "profile-bookmark-tag-button"
        bookmarkTagButton.translatesAutoresizingMaskIntoConstraints = false

        bookmarkFloatingBar.addArrangedSubview(bookmarkRestrictControl)
        bookmarkFloatingBar.addArrangedSubview(bookmarkTagButton)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bookmarkFloatingBar.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            bookmarkFloatingBar.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14),
            bookmarkFloatingBar.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 28),
            bookmarkFloatingBar.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -28),
            bookmarkRestrictControl.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightStandalone),
            bookmarkTagButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightStandalone),
            bookmarkTagButton.widthAnchor.constraint(lessThanOrEqualToConstant: 240),
        ])

        updateBookmarkFloatingBarContent()
    }

    private func updateBookmarkFloatingBarContent() {
        let lang = PixAPRuntime.shared.settings.language
        let restrictTitles = [
            PixAPL10n.text("public", language: lang, fallback: "公开"),
            PixAPL10n.text("filter_private", language: lang, fallback: "私密"),
        ]
        if bookmarkRestrictControl.titles != restrictTitles {
            bookmarkRestrictControl.configure(titles: restrictTitles, selectedIndex: bookmarkRestrictIndex)
        } else {
            bookmarkRestrictControl.selectedSegmentIndex = bookmarkRestrictIndex
        }
        bookmarkRestrictControl.isHidden = !profile.isMe

        let active = selectedBookmarkTag != nil
        var cfg = active ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: "tag",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        )
        cfg.title = selectedBookmarkTag ?? PixAPL10n.text("tag", language: lang, fallback: "标签")
        cfg.titleLineBreakMode = .byTruncatingTail
        cfg.imagePadding = 5
        cfg.baseForegroundColor = active ? .white : .label
        if active { cfg.baseBackgroundColor = view.tintColor }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 13, bottom: 7, trailing: 13)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13.5, weight: .medium)
            return out
        }
        bookmarkTagButton.configuration = cfg

        var actions: [UIAction] = [
            UIAction(
                title: PixAPL10n.text("all_tags", language: lang, fallback: "全部标签"),
                state: selectedBookmarkTag == nil ? .on : .off
            ) { [weak self] _ in
                self?.selectBookmarkTag(nil)
            }
        ]
        for tag in bookmarkTags.prefix(40) {
            actions.append(
                UIAction(
                    title: "#\(tag.name) (\(tag.count))",
                    state: selectedBookmarkTag == tag.name ? .on : .off
                ) { [weak self] _ in
                    self?.selectBookmarkTag(tag.name)
                }
            )
        }
        bookmarkTagButton.menu = UIMenu(
            title: PixAPL10n.text("bookmark_tag_filter_title", language: lang, fallback: "按收藏标签筛选"),
            children: actions
        )
    }

    private func syncBookmarkFloatingBarVisibility(animated: Bool, forceReveal: Bool = false) {
        let onBookmarks = primaryTab == PrimaryTab.bookmarks.rawValue
        guard onBookmarks else {
            bookmarkFloatingBarHidden = true
            updateStatusViewsPosition()
            if animated && !UIAccessibility.isReduceMotionEnabled && !bookmarkFloatingBar.isHidden {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                    self.bookmarkFloatingBar.alpha = 0
                    self.bookmarkFloatingBar.transform = CGAffineTransform(translationX: 0, y: 24)
                } completion: { _ in
                    if self.primaryTab != PrimaryTab.bookmarks.rawValue {
                        self.bookmarkFloatingBar.isHidden = true
                        self.bookmarkFloatingBar.isUserInteractionEnabled = false
                    }
                }
            } else {
                bookmarkFloatingBar.alpha = 0
                bookmarkFloatingBar.transform = .identity
                bookmarkFloatingBar.isHidden = true
                bookmarkFloatingBar.isUserInteractionEnabled = false
            }
            return
        }

        updateBookmarkFloatingBarContent()
        let shouldHide = forceReveal ? false : bookmarkFloatingBarHidden
        setBookmarkFloatingBarHidden(shouldHide, animated: animated, forceApply: true)
    }

    private func setBookmarkFloatingBarHidden(_ hidden: Bool, animated: Bool, forceApply: Bool = false) {
        guard primaryTab == PrimaryTab.bookmarks.rawValue else { return }
        guard forceApply || hidden != bookmarkFloatingBarHidden else { return }
        bookmarkFloatingBarHidden = hidden
        updateStatusViewsPosition()

        if !hidden {
            let wasHidden = bookmarkFloatingBar.isHidden
            bookmarkFloatingBar.isHidden = false
            bookmarkFloatingBar.isUserInteractionEnabled = true
            if animated && !UIAccessibility.isReduceMotionEnabled {
                if wasHidden {
                    bookmarkFloatingBar.alpha = 0
                    bookmarkFloatingBar.transform = CGAffineTransform(translationX: 0, y: 24)
                }
                UIView.animate(
                    springDuration: 0.34,
                    bounce: 0.12,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.bookmarkFloatingBar.alpha = 1
                    self.bookmarkFloatingBar.transform = .identity
                }
            } else {
                bookmarkFloatingBar.alpha = 1
                bookmarkFloatingBar.transform = .identity
            }
        } else {
            bookmarkFloatingBar.isUserInteractionEnabled = false
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(
                    springDuration: 0.30,
                    bounce: 0.0,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.bookmarkFloatingBar.alpha = 0
                    self.bookmarkFloatingBar.transform = CGAffineTransform(translationX: 0, y: 26)
                } completion: { _ in
                    if self.bookmarkFloatingBarHidden || self.primaryTab != PrimaryTab.bookmarks.rawValue {
                        self.bookmarkFloatingBar.isHidden = true
                    }
                }
            } else {
                bookmarkFloatingBar.alpha = 0
                bookmarkFloatingBar.transform = CGAffineTransform(translationX: 0, y: 26)
                bookmarkFloatingBar.isHidden = true
            }
        }
    }

    private func resetBookmarksForFilterChange() {
        bookmarkItems = []
        bookmarksNextUrl = nil
        bookmarksLoaded = false
        let topY = -collectionView.adjustedContentInset.top
        if collectionView.contentOffset.y > topY {
            collectionView.setContentOffset(CGPoint(x: 0, y: topY), animated: false)
        }
        lastScrollY = collectionView.contentOffset.y
        bookmarkScrollAnchorY = lastScrollY
        bookmarkScrollDirection = 0
        waterfallLayout.invalidateLayout()
        UIView.performWithoutAnimation { collectionView.reloadSections(IndexSet(integer: Section.content.rawValue)) }
        updatePinnedBarForCurrentScroll(animated: true)
        setBookmarkFloatingBarHidden(false, animated: true)
        updateStatusViewsPosition()
        updateContentStatusViews()
    }

    @objc private func handleBookmarkRestrictChanged() {
        let next = bookmarkRestrictControl.selectedSegmentIndex
        guard next != bookmarkRestrictIndex else { return }
        PixAPHaptics.selection()
        bookmarkRestrictIndex = next
        selectedBookmarkTag = nil
        bookmarkTags = []
        bookmarkTagsRestrictLoaded = nil
        updateBookmarkFloatingBarContent()
        resetBookmarksForFilterChange()
        fetchBookmarkTagsIfNeeded(force: true)
        fetchBookmarks(reset: true)
    }

    private func selectBookmarkTag(_ tag: String?) {
        guard selectedBookmarkTag != tag else { return }
        PixAPHaptics.selection()
        selectedBookmarkTag = tag
        updateBookmarkFloatingBarContent()
        resetBookmarksForFilterChange()
        fetchBookmarks(reset: true)
    }

    // 用户决策：画师主页右上角三点菜单移除「画师详情」，将「分享」置于第一项。
    private func rebuildMoreMenu() {
        let lang = PixAPRuntime.shared.settings.language
        let isMe = profile.isMe
        let shareAction = UIAction(
            title: PixAPL10n.text("share", language: lang, fallback: "分享"),
            image: UIImage(systemName: "square.and.arrow.up")
        ) { [weak self] _ in
            self?.handleShare()
        }
        let relatedArtists = UIAction(
            title: PixAPL10n.text("related_artists", language: lang, fallback: "相关画师"),
            image: UIImage(systemName: "person.2")
        ) { [weak self] _ in
            self?.openRelatedArtistsList()
        }
        let copyInfo = UIAction(
            title: PixAPL10n.text("profile_copy_info", language: lang, fallback: "复制画师信息"),
            image: UIImage(systemName: "doc.on.doc")
        ) { [weak self] _ in
            guard let self else { return }
            let name = self.profile.name
            UIPasteboard.general.string = "\(name) (https://www.pixiv.net/users/\(self.userId))"
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
        }

        var children: [UIMenuElement] = [shareAction, relatedArtists]
        if !isMe && PixAPRuntime.shared.settings.subscriptionListsEnabled {
            let creator = SubscriptionCreatorItem(
                userId: userId,
                name: profile.name,
                avatarURL: profile.avatarUrl.isEmpty ? profile.avatarPath : profile.avatarUrl
            )
            let createMode: SubscriptionListMode = (primaryTab == PrimaryTab.novels.rawValue) ? .novel : (entrySourceMode ?? .illust)
            children.append(
                SubscriptionQuickAddMenuHelper.makeCreatorMenuElement(
                    creator: creator,
                    entrySourceMode: entrySourceMode,
                    createMode: createMode,
                    presenterProvider: { [weak self] in self }
                )
            )
        }
        if !isMe {
            let privateFollow = UIAction(
                title: PixAPL10n.text("profile_private_follow", language: lang, fallback: "悄悄关注"),
                image: UIImage(systemName: "lock")
            ) { [weak self] _ in
                guard let self else { return }
                self.toggleFollow(isPrivate: true)
            }
            children.append(privateFollow)
        }
        children.append(copyInfo)
        if !isMe {
            let muteAuthor = UIAction(
                title: PixAPL10n.text("profile_mute_artist", language: lang, fallback: "屏蔽画师"),
                image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                attributes: .destructive
            ) { [weak self] _ in
                guard let self else { return }
                let uid = self.userId
                Task {
                    await NativeCoreService.shared.muteAuthor(id: uid)
                }
                self.handleBack()
            }
            children.append(UIMenu(options: .displayInline, children: [muteAuthor]))
        }
        moreButton.menu = UIMenu(title: "", children: children)
    }

    // MARK: - Parallel, Lazy & Paginated Networking (#13)

    private func fetchProfile() {
        errorStateView.hide()
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        let tag = selectedBookmarkTag
        let includeBookmarks = primaryTab == PrimaryTab.bookmarks.rawValue
        let uid = userId
        profileGeneration += 1
        let pGen = profileGeneration
        illustsGeneration += 1
        let iGen = illustsGeneration
        isLoadingMoreIllusts = true
        if includeBookmarks {
            bookmarksGeneration += 1
            isLoadingMoreBookmarks = true
        }
        let bGen = bookmarksGeneration
        updateContentStatusViews()

        Task { @MainActor [weak self] in
            let decoded = await NativeCoreService.shared.fetchUserProfile(
                id: uid,
                workType: "illust",
                restrict: restrict,
                bookmarkTag: tag,
                includeBookmarks: includeBookmarks
            )
            guard let self, self.profileGeneration == pGen else { return }
            self.refreshControl.endRefreshing()
            guard let decoded else {
                if self.illustsGeneration == iGen {
                    self.isLoadingMoreIllusts = false
                }
                if includeBookmarks, self.bookmarksGeneration == bGen {
                    self.isLoadingMoreBookmarks = false
                }
                let lang = PixAPRuntime.shared.settings.language
                if !self.hasLoadedProfile {
                    self.contentEmptyLabel.isHidden = true
                    self.errorStateView.show(message: nil) { [weak self] in
                        self?.fetchProfile()
                    }
                } else {
                    NativeHUD.showError(PixAPL10n.text("loading_failed_retry_message", language: lang, fallback: "加载失败，点击重试"))
                }
                self.updateContentStatusViews()
                return
            }
            self.hasLoadedProfile = true
            self.errorStateView.hide()
            self.profile = decoded
            self.rebuildMoreMenu()
            self.config = decoded.config
            self.applyWaterfallHorizontalInsets()
            if self.illustsGeneration == iGen {
                self.illustItems = decoded.works
                self.illustNextUrl = decoded.worksNextUrl
                self.illustsLoaded = true
                self.isLoadingMoreIllusts = false
                self.tabErrors[PrimaryTab.illust.rawValue] = nil
            }
            if includeBookmarks, self.bookmarksGeneration == bGen {
                if let books = decoded.bookmarks {
                    self.bookmarkItems = books
                    self.bookmarksNextUrl = decoded.bookmarksNextUrl
                    self.bookmarksLoaded = true
                    self.tabErrors[PrimaryTab.bookmarks.rawValue] = nil
                }
                self.isLoadingMoreBookmarks = false
            }
            self.updateBookmarkFloatingBarContent()
            self.activeDetailSheet?.updateProfile(
                self.profile,
                translatedBio: self.translatedBio,
                showingOriginal: self.showingOriginalBio,
                animated: false
            )
            self.config = decoded.config
            self.waterfallLayout.defaultColumns = max(1, decoded.config.columns)
            self.waterfallLayout.invalidateLayout()
            self.collectionView.reloadData()
            self.triggerBioTranslationIfNeeded()
            self.activePager?.updateItems(self.activeArtworks)
            self.updateContentStatusViews()
        }
    }

    private func fetchWorks(isManga: Bool, reset: Bool) {
        let workType = isManga ? "manga" : "illust"
        let targetTab = isManga ? PrimaryTab.manga.rawValue : PrimaryTab.illust.rawValue
        let uid = userId
        let gen: Int
        let cursor: String?
        if isManga {
            if reset {
                artworkPrefetcher?.cancelAll()
                mangaGeneration += 1
                isLoadingMoreManga = true
                mangaNextUrl = nil
                mangaLoaded = false
                tabErrors[targetTab] = nil
                if primaryTab == targetTab {
                    updateContentStatusViews()
                }
            } else {
                guard !isLoadingMoreManga, let next = mangaNextUrl, !next.isEmpty else { return }
                isLoadingMoreManga = true
            }
            gen = mangaGeneration
            cursor = reset ? nil : mangaNextUrl
        } else {
            if reset {
                artworkPrefetcher?.cancelAll()
                illustsGeneration += 1
                isLoadingMoreIllusts = true
                illustNextUrl = nil
                illustsLoaded = false
                tabErrors[targetTab] = nil
                if primaryTab == targetTab {
                    updateContentStatusViews()
                }
            } else {
                guard !isLoadingMoreIllusts, let next = illustNextUrl, !next.isEmpty else { return }
                isLoadingMoreIllusts = true
            }
            gen = illustsGeneration
            cursor = reset ? nil : illustNextUrl
        }

        Task { @MainActor [weak self] in
            let page = await NativeCoreService.shared.fetchUserWorksPage(
                userId: uid,
                workType: workType,
                nextUrl: cursor
            )
            guard let self else { return }
            if isManga {
                guard self.mangaGeneration == gen else { return }
                self.isLoadingMoreManga = false
                if let err = page.error, !err.isEmpty {
                    if self.mangaItems.isEmpty {
                        self.tabErrors[targetTab] = err
                    } else if self.primaryTab == targetTab {
                        NativeHUD.showError(err)
                    }
                    if self.primaryTab == targetTab {
                        self.updateContentStatusViews()
                    }
                    return
                }
                self.tabErrors[targetTab] = nil
                self.mangaLoaded = true
                self.mangaNextUrl = page.nextUrl
                let oldCount = self.mangaItems.count
                if reset {
                    self.mangaItems = page.items
                } else {
                    let seen = Set(self.mangaItems.map(\.id))
                    self.mangaItems.append(contentsOf: page.items.filter { !seen.contains($0.id) })
                }
                if self.primaryTab == targetTab {
                    self.applyContentSectionUpdate(oldCount: oldCount, newCount: self.mangaItems.count, isPureTailAppend: !reset)
                    self.activePager?.updateItems(self.activeArtworks)
                    self.updateContentStatusViews()
                }
            } else {
                guard self.illustsGeneration == gen else { return }
                self.isLoadingMoreIllusts = false
                if let err = page.error, !err.isEmpty {
                    if self.illustItems.isEmpty {
                        self.tabErrors[targetTab] = err
                    } else if self.primaryTab == targetTab {
                        NativeHUD.showError(err)
                    }
                    if self.primaryTab == targetTab {
                        self.updateContentStatusViews()
                    }
                    return
                }
                self.tabErrors[targetTab] = nil
                self.illustsLoaded = true
                self.illustNextUrl = page.nextUrl
                let oldCount = self.illustItems.count
                if reset {
                    self.illustItems = page.items
                } else {
                    let seen = Set(self.illustItems.map(\.id))
                    self.illustItems.append(contentsOf: page.items.filter { !seen.contains($0.id) })
                }
                if self.primaryTab == targetTab {
                    self.applyContentSectionUpdate(oldCount: oldCount, newCount: self.illustItems.count, isPureTailAppend: !reset)
                    self.activePager?.updateItems(self.activeArtworks)
                    self.updateContentStatusViews()
                }
            }
        }
    }

    private func fetchBookmarks(reset: Bool) {
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        let tag = selectedBookmarkTag
        let uid = userId
        let bookmarksTab = PrimaryTab.bookmarks.rawValue
        if reset {
            artworkPrefetcher?.cancelAll()
            bookmarksGeneration += 1
            isLoadingMoreBookmarks = true
            bookmarksNextUrl = nil
            bookmarksLoaded = false
            tabErrors[bookmarksTab] = nil
            if primaryTab == bookmarksTab {
                updateContentStatusViews()
            }
        } else {
            guard !isLoadingMoreBookmarks, let cursor = bookmarksNextUrl, !cursor.isEmpty else { return }
            isLoadingMoreBookmarks = true
        }
        let gen = bookmarksGeneration
        let cursor = reset ? nil : bookmarksNextUrl
        Task { @MainActor [weak self] in
            let page = await NativeCoreService.shared.fetchUserBookmarksPage(
                userId: uid,
                restrict: restrict,
                tag: tag,
                nextUrl: cursor
            )
            guard let self, self.bookmarksGeneration == gen else { return }
            self.isLoadingMoreBookmarks = false
            if let err = page.error, !err.isEmpty {
                if self.bookmarkItems.isEmpty {
                    self.tabErrors[bookmarksTab] = err
                } else if self.primaryTab == bookmarksTab {
                    NativeHUD.showError(err)
                }
                if self.primaryTab == bookmarksTab {
                    self.updateContentStatusViews()
                }
                return
            }
            self.tabErrors[bookmarksTab] = nil
            self.bookmarksLoaded = true
            self.bookmarksNextUrl = page.nextUrl
            let oldCount = self.bookmarkItems.count
            if reset {
                self.bookmarkItems = page.items
            } else {
                let seen = Set(self.bookmarkItems.map(\.id))
                self.bookmarkItems.append(contentsOf: page.items.filter { !seen.contains($0.id) })
            }
            if self.primaryTab == bookmarksTab {
                self.applyContentSectionUpdate(oldCount: oldCount, newCount: self.bookmarkItems.count, isPureTailAppend: !reset)
                self.activePager?.updateItems(self.activeArtworks)
                self.updateContentStatusViews()
            }
        }
    }

    private func fetchBookmarkTagsIfNeeded(force: Bool = false) {
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        guard force || bookmarkTagsRestrictLoaded != restrict else { return }
        bookmarkTagsRestrictLoaded = restrict
        let uid = userId
        Task { @MainActor [weak self] in
            let tags = await NativeCoreService.shared.fetchUserBookmarkTags(userId: uid, restrict: restrict)
            guard let self else { return }
            let currentRestrict = self.bookmarkRestrictIndex == 0 ? "public" : "private"
            guard currentRestrict == restrict else { return }
            self.bookmarkTags = tags
            self.updateBookmarkFloatingBarContent()
        }
    }

    private func fetchNovels(reset: Bool) {
        let uid = userId
        let novelsTab = PrimaryTab.novels.rawValue
        if reset {
            novelsGeneration += 1
            novelAIFilterTasks.cancelAll()
            isLoadingMoreNovels = true
            novelsNextUrl = nil
            novelsLoaded = false
            tabErrors[novelsTab] = nil
            if primaryTab == novelsTab {
                updateContentStatusViews()
            }
        } else {
            guard !isLoadingMoreNovels, let cursor = novelsNextUrl, !cursor.isEmpty else { return }
            isLoadingMoreNovels = true
        }
        let gen = novelsGeneration
        let cursor = reset ? nil : novelsNextUrl
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resp = try await PixAPRuntime.shared.api.getUserNovels(userId: uid, nextURL: cursor)
                guard self.novelsGeneration == gen else { return }
                let visibleNovels = NovelContentFilter.filterDiscoveryNovels(resp.novels, allowAI: true)
                self.isLoadingMoreNovels = false
                self.tabErrors[novelsTab] = nil
                self.novelsLoaded = true
                self.novelsNextUrl = resp.nextUrl
                let oldCount = self.novelsItems.count
                let newlyAdded: [PixivNovel]
                if reset {
                    self.novelsItems = visibleNovels
                    newlyAdded = visibleNovels
                } else {
                    let seen = Set(self.novelsItems.map(\.id))
                    let fresh = visibleNovels.filter { !seen.contains($0.id) }
                    newlyAdded = fresh
                    self.novelsItems.append(contentsOf: fresh)
                }
                if self.primaryTab == novelsTab {
                    self.applyContentSectionUpdate(oldCount: oldCount, newCount: self.novelsItems.count, isPureTailAppend: !reset)
                    self.updateContentStatusViews()
                }
                if !newlyAdded.isEmpty {
                    self.novelAIFilterTasks.track(
                        SmartWorkAIFilterRunner.schedule(novels: newlyAdded) { [weak self] blockedIDs in
                            guard let self, self.novelsGeneration == gen else { return }
                            if self.primaryTab == novelsTab {
                                let removed = ViewportSafeCollectionRemoval.apply(
                                    blockedIDs: blockedIDs,
                                    idOf: \.id,
                                    section: Section.content.rawValue,
                                    currentItems: self.novelsItems,
                                    collectionView: self.collectionView,
                                    waterfallLayout: self.waterfallLayout,
                                    commitItems: { self.novelsItems = $0 }
                                )
                                if !removed.isEmpty {
                                    self.updateContentStatusViews()
                                }
                            } else {
                                self.novelsItems.removeAll { blockedIDs.contains($0.id) }
                            }
                        }
                    )
                }
            } catch {
                guard self.novelsGeneration == gen else { return }
                self.isLoadingMoreNovels = false
                if self.novelsItems.isEmpty {
                    self.tabErrors[novelsTab] = error.localizedDescription
                } else if self.primaryTab == novelsTab {
                    NativeHUD.showError(error.localizedDescription)
                }
                if self.primaryTab == novelsTab {
                    self.updateContentStatusViews()
                }
            }
        }
    }

    private func updateContentStatusViews() {
        updateStatusViewsPosition()
        guard errorStateView.isHidden else {
            contentEmptyLabel.isHidden = true
            contentErrorStack.isHidden = true
            contentLoadingIndicator.stopAnimating()
            return
        }
        // 用户决策：画师主页任一栏目为空时，统一显示「这里什么也没有喵」；请求出错则展示带重试按钮的错误态，避免误报为空。
        let lang = PixAPRuntime.shared.settings.language
        let emptyMeow = PixAPL10n.text("profile_empty_section_meow", language: lang, fallback: "这里什么也没有喵")
        let isPullRefreshing = refreshControl.isRefreshing

        defer { updateStatusViewsPosition() }

        let isLoadingEmpty: Bool
        let isLoaded: Bool
        let isEmpty: Bool
        switch primaryTab {
        case PrimaryTab.illust.rawValue:
            isEmpty = illustItems.isEmpty
            isLoadingEmpty = isLoadingMoreIllusts && isEmpty
            isLoaded = illustsLoaded
        case PrimaryTab.manga.rawValue:
            isEmpty = mangaItems.isEmpty
            isLoadingEmpty = isLoadingMoreManga && isEmpty
            isLoaded = mangaLoaded
        case PrimaryTab.novels.rawValue:
            isEmpty = novelsItems.isEmpty
            isLoadingEmpty = isLoadingMoreNovels && isEmpty
            isLoaded = novelsLoaded
        case PrimaryTab.bookmarks.rawValue:
            isEmpty = bookmarkItems.isEmpty
            isLoadingEmpty = isLoadingMoreBookmarks && isEmpty
            isLoaded = bookmarksLoaded
        default:
            contentLoadingIndicator.stopAnimating()
            contentEmptyLabel.isHidden = true
            contentErrorStack.isHidden = true
            return
        }

        if isLoadingEmpty {
            if !isPullRefreshing {
                contentLoadingIndicator.startAnimating()
            } else {
                contentLoadingIndicator.stopAnimating()
            }
            contentEmptyLabel.isHidden = true
            contentErrorStack.isHidden = true
            return
        }

        contentLoadingIndicator.stopAnimating()
        if isEmpty, let err = tabErrors[primaryTab], !err.isEmpty {
            contentEmptyLabel.isHidden = true
            contentErrorLabel.text = err
            var retryCfg = contentErrorRetryButton.configuration ?? UIButton.Configuration.prominentGlass()
            retryCfg.title = PixAPL10n.text("retry", language: lang, fallback: "重试")
            contentErrorRetryButton.configuration = retryCfg
            contentErrorStack.isHidden = false
            return
        }

        contentErrorStack.isHidden = true
        contentEmptyLabel.text = emptyMeow
        contentEmptyLabel.isHidden = !isLoaded || !isEmpty
    }

    private func triggerBioTranslationIfNeeded() {
        let rawBio = profile.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawBio.isEmpty, TranslationService.shared.canTranslate else { return }
        if rawBio == lastTranslatedBioSource && (bioTranslationCompleted || bioTranslationHandle != nil) {
            return
        }
        bioTranslationHandle?.cancel()
        bioTranslationHandle = nil
        bioTranslationCompleted = false
        lastTranslatedBioSource = rawBio
        var finishedSync = false
        let handle = TranslationService.shared.translateLongText(
            text: rawBio,
            context: .none
        ) { [weak self] translated, fromCache, isFinal in
            if isFinal {
                finishedSync = true
            }
            guard let self, self.profile.comment.trimmingCharacters(in: .whitespacesAndNewlines) == rawBio else { return }
            self.translatedBio = translated
            if isFinal {
                self.bioTranslationCompleted = true
                self.bioTranslationHandle = nil
            }
            self.reconfigureVisibleHeaderCell()
            self.activeDetailSheet?.updateProfile(
                self.profile,
                translatedBio: translated,
                showingOriginal: self.showingOriginalBio,
                animated: !fromCache
            )
        }
        if !finishedSync {
            bioTranslationHandle = handle
        }
    }

    private func presentProfileDetailSheet() {
        // 用户决策：画师详情从作者信息卡小字（或右上角三点菜单）触发，以原生弹窗 Sheet 展示。
        PixAPHaptics.selection()
        weak var presentedSheet: ProfileDetailSheetViewController?
        let sheetVC = ProfileDetailSheetViewController(
            profile: profile,
            translatedBio: translatedBio,
            showingOriginal: showingOriginalBio,
            onToggleTranslation: { [weak self] in
                guard let self else { return }
                self.showingOriginalBio.toggle()
                self.activeDetailSheet?.updateProfile(
                    self.profile,
                    translatedBio: self.translatedBio,
                    showingOriginal: self.showingOriginalBio,
                    animated: true
                )
                self.reconfigureVisibleHeaderCell()
            },
            onTapFollowing: { [weak self] in
                guard let self else { return }
                if let sheet = presentedSheet, sheet.presentingViewController != nil {
                    sheet.dismiss(animated: true) { [weak self] in
                        self?.openFollowingList()
                    }
                } else {
                    self.openFollowingList()
                }
            },
            onOpenURL: { [weak self] urlString, presenter in
                self?.openExternalLink(urlString, from: presenter)
            }
        )
        presentedSheet = sheetVC
        activeDetailSheet = sheetVC
        let nav = UINavigationController(rootViewController: sheetVC)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            sheet.preferredCornerRadius = 28
        }
        present(nav, animated: true)
    }

    @objc private func handleRefresh() {
        switch primaryTab {
        case PrimaryTab.manga.rawValue:
            fetchWorks(isManga: true, reset: true)
        case PrimaryTab.novels.rawValue:
            fetchNovels(reset: true)
        case PrimaryTab.bookmarks.rawValue:
            fetchBookmarkTagsIfNeeded(force: true)
        default:
            break
        }
        fetchProfile()
    }

    @objc func handleBack() {
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleShare() {
        let url = URL(string: "https://www.pixiv.net/users/\(userId)")!
        let vc = UIActivityViewController(activityItems: [profile.name, url], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = moreButton
            pop.sourceRect = moreButton.bounds
        }
        present(vc, animated: true)
    }

    @objc private func handlePinnedSegmentChanged() {
        switchPrimaryTab(to: pinnedSegmented.selectedSegmentIndex)
    }

    private func switchPrimaryTab(to idx: Int) {
        guard idx != primaryTab else { return }
        primaryTab = idx
        pinnedSegmented.setSelectedIndex(idx, animated: true)
        PixAPHaptics.selection()
        rebuildMoreMenu()

        updateCollectionBottomInset()

        switch idx {
        case PrimaryTab.illust.rawValue:
            if !illustsLoaded && !isLoadingMoreIllusts {
                fetchWorks(isManga: false, reset: true)
            }
        case PrimaryTab.manga.rawValue:
            if !mangaLoaded && !isLoadingMoreManga {
                fetchWorks(isManga: true, reset: true)
            }
        case PrimaryTab.novels.rawValue:
            if !novelsLoaded && !isLoadingMoreNovels {
                fetchNovels(reset: true)
            }
        case PrimaryTab.bookmarks.rawValue:
            if !bookmarksLoaded && !isLoadingMoreBookmarks {
                fetchBookmarks(reset: true)
            }
            fetchBookmarkTagsIfNeeded()
        default:
            break
        }

        lastScrollY = collectionView.contentOffset.y
        bookmarkScrollAnchorY = lastScrollY
        bookmarkScrollDirection = 0
        if let headerCell = collectionView.cellForItem(
            at: IndexPath(item: 0, section: Section.header.rawValue)
        ) as? ProfileHeaderCell {
            headerCell.setSelectedPrimaryTab(idx, animated: true)
        }
        waterfallLayout.invalidateLayout()
        UIView.performWithoutAnimation { collectionView.reloadSections(IndexSet(integer: Section.content.rawValue)) }
        updatePinnedBarForCurrentScroll(animated: true)
        updateContentStatusViews()
        syncBookmarkFloatingBarVisibility(animated: true, forceReveal: idx == PrimaryTab.bookmarks.rawValue)
    }

    private func toggleFollow(isPrivate: Bool = false) {
        guard !profile.isMe else { return }
        followGeneration &+= 1
        let generation = followGeneration
        let previousFollowed = profile.isFollowed
        let nextFollowed = isPrivate ? true : !previousFollowed
        profile = profile.withFollowed(nextFollowed)
        PixAPHaptics.selection()
        reconfigureVisibleHeaderCell()
        let uid = userId
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await NativeCoreService.shared.followAuthorWithResult(
                id: uid,
                follow: nextFollowed,
                isPrivate: isPrivate
            )
            guard self.followGeneration == generation else { return }
            if !ok {
                self.profile = self.profile.withFollowed(previousFollowed)
                self.reconfigureVisibleHeaderCell()
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
        }
    }

    @objc private func handleIllustBookmarkDidChange(_ notification: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: notification) else { return }
        applyArtworkBookmarkUpdate(id: event.illustId, isBookmarked: event.isBookmarked, animated: false)
    }

    private func toggleArtworkBookmark(id: Int, isPrivate: Bool, showPrivateTip: Bool = false) {
        guard let existingItem = illustItems.first(where: { $0.id == id }) ?? mangaItems.first(where: { $0.id == id }) ?? bookmarkItems.first(where: { $0.id == id }) else { return }
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let previousBookmarked = existingItem.isBookmarked
        let nextState = isPrivate ? true : !previousBookmarked
        let ticket = bookmarkSync.beginLocalRequest(id: id, baseline: previousBookmarked)
        applyArtworkBookmarkUpdate(id: id, isBookmarked: nextState, animated: true)
        PixAPHaptics.impact(.light)
        FeedBookmarkSyncTracker.commitMutation(id: id, previousBookmarked: previousBookmarked, isPrivate: isPrivate ? true : nil, showPrivateTip: showPrivateTip, requestScope: requestScope) { [weak self] actual in
            guard let self else { return }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: actual)
            guard decision.shouldApply else { return }
            self.applyArtworkBookmarkUpdate(id: id, isBookmarked: decision.targetState, animated: false)
            if decision.showError { NativeHUD.showError(PixAPL10n.text("failed", language: PixAPRuntime.shared.settings.language, fallback: "操作失败")) }
        }
    }

    private func applyContentSectionUpdate(oldCount: Int, newCount: Int, isPureTailAppend: Bool) {
        if isPureTailAppend,
           oldCount > 0,
           newCount >= oldCount,
           collectionView.window != nil,
           collectionView.numberOfSections == Section.allCases.count,
           collectionView.numberOfItems(inSection: Section.content.rawValue) == oldCount {
            guard newCount > oldCount else { return }
            let paths = (oldCount..<newCount).map { IndexPath(item: $0, section: Section.content.rawValue) }
            waterfallLayout.markNextUpdateAsPureTailAppend()
            collectionView.insertItems(at: paths)
        } else {
            waterfallLayout.invalidateLayout()
            collectionView.reloadData()
        }
    }

    private func applyArtworkBookmarkUpdate(id: Int, isBookmarked: Bool, animated: Bool = false) {
        let sec = Section.content.rawValue
        let p0 = FeedBookmarkSyncTracker.patch(items: &illustItems, id: id, isBookmarked: isBookmarked, collectionView: primaryTab == PrimaryTab.illust.rawValue ? collectionView : nil, section: sec, animated: animated)
        let p1 = FeedBookmarkSyncTracker.patch(items: &mangaItems, id: id, isBookmarked: isBookmarked, collectionView: primaryTab == PrimaryTab.manga.rawValue ? collectionView : nil, section: sec, animated: animated)
        let p2 = FeedBookmarkSyncTracker.patch(items: &bookmarkItems, id: id, isBookmarked: isBookmarked, collectionView: primaryTab == PrimaryTab.bookmarks.rawValue ? collectionView : nil, section: sec, animated: animated)
        if p0 || p1 || p2 { activePager?.updateItems(activeArtworks) }
    }

    private func openExternalLink(_ rawURL: String, from presenter: UIViewController? = nil) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalized), let scheme = url.scheme?.lowercased() else { return }
        if scheme == "http" || scheme == "https" {
            PixAPHaptics.impact(.light)
            PixAPPlatformCapabilities.openWebURL(url, from: presenter ?? self, modalPresentationStyle: .pageSheet)
        } else if scheme == "mailto" {
            PixAPHaptics.impact(.light)
            UIApplication.shared.open(url)
        }
    }

    private func openFollowingList() {
        PixAPHaptics.selection()
        let vc = UserFollowingListViewController(
            userId: userId,
            userName: profile.name,
            isMe: profile.isMe
        )
        if let nav = navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .overFullScreen
            nav.modalPresentationCapturesStatusBarAppearance = true
            nav.enableSystemEdgeSwipeBack()
            present(nav, animated: true)
        }
    }

    // 用户决策：画师主页右上角更多菜单提供「相关画师」入口，复用双层圆角 3 图画师卡片列表与分页展示。
    private func openRelatedArtistsList() {
        PixAPHaptics.selection()
        let vc = UserFollowingListViewController(
            userId: userId,
            userName: profile.name,
            isMe: false,
            mode: .relatedArtists(seedUserId: userId)
        )
        if let nav = navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .overFullScreen
            nav.modalPresentationCapturesStatusBarAppearance = true
            nav.enableSystemEdgeSwipeBack()
            present(nav, animated: true)
        }
    }

    func openNovel(_ novel: PixivNovel) {
        let novelId = novel.id
        PixAPNovelZoomPresenter.present(
            novelId: novelId,
            preloadedNovel: novel,
            from: self,
            preferNavigationPush: navigationController != nil,
            explicitSourceProvider: { [weak self] in
                self?.sourceNovelView(forNovelID: novelId)
            }
        )
    }

    private func sourceNovelView(forNovelID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window, collectionView.window === win,
              primaryTab == PrimaryTab.novels.rawValue,
              let idx = novelsItems.firstIndex(where: { $0.id == id }) else { return nil }
        let section = Section.content.rawValue
        guard collectionView.numberOfSections > section,
              idx < collectionView.numberOfItems(inSection: section) else { return nil }
        let indexPath = IndexPath(item: idx, section: section)
        let resolveCover: (ProfileNovelCell?) -> UIView? = { cell in
            guard let cell else { return nil }
            let candidate = cell.contentView.subviews.first?.subviews.first ?? cell.contentView
            return PixAPZoomTransitionValidator.validSourceView(candidate, in: win)
        }
        if let cell = collectionView.cellForItem(at: indexPath) as? ProfileNovelCell,
           let valid = resolveCover(cell) {
            return valid
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return resolveCover(collectionView.cellForItem(at: indexPath) as? ProfileNovelCell)
    }

    private func triggerPaginationIfNeeded() {
        switch primaryTab {
        case PrimaryTab.illust.rawValue:
            fetchWorks(isManga: false, reset: false)
        case PrimaryTab.manga.rawValue:
            fetchWorks(isManga: true, reset: false)
        case PrimaryTab.novels.rawValue:
            fetchNovels(reset: false)
        case PrimaryTab.bookmarks.rawValue:
            fetchBookmarks(reset: false)
        default:
            break
        }
    }

    private func configureHeaderCell(_ cell: ProfileHeaderCell) {
        let bio = (!showingOriginalBio && TranslationService.shared.isFeatureAvailable && (translatedBio?.isEmpty == false)) ? (translatedBio ?? profile.comment) : profile.comment
        let addToListMenu: UIMenu?
        if !profile.isMe && PixAPRuntime.shared.settings.subscriptionListsEnabled {
            let creator = SubscriptionCreatorItem(
                userId: userId,
                name: profile.name,
                avatarURL: profile.avatarUrl.isEmpty ? profile.avatarPath : profile.avatarUrl
            )
            addToListMenu = SubscriptionQuickAddMenuHelper.makeCreatorDirectMenu(
                creator: creator,
                entrySourceMode: entrySourceMode,
                createModeProvider: { [weak self] in
                    guard let self else { return .illust }
                    return (self.primaryTab == PrimaryTab.novels.rawValue) ? .novel : (self.entrySourceMode ?? .illust)
                },
                presenterProvider: { [weak self] in self }
            )
        } else {
            addToListMenu = nil
        }
        cell.configure(
            profile: profile,
            bioPreviewText: bio,
            primaryTab: primaryTab,
            addToListMenu: addToListMenu,
            onSelectPrimary: { [weak self] in self?.switchPrimaryTab(to: $0) },
            onToggleFollow: { [weak self] in self?.toggleFollow() },
            onPrivateFollow: { [weak self] in self?.toggleFollow(isPrivate: true) },
            onTapFollowing: { [weak self] in self?.openFollowingList() },
            onTapDetail: { [weak self] in self?.presentProfileDetailSheet() }
        )
    }

    private func reconfigureVisibleHeaderCell() {
        if let cell = collectionView.cellForItem(at: IndexPath(item: 0, section: Section.header.rawValue)) as? ProfileHeaderCell {
            configureHeaderCell(cell)
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        Section.allCases.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        guard let sec = Section(rawValue: section) else { return 0 }
        switch sec {
        case .header:
            return 1
        case .content:
            switch primaryTab {
            case PrimaryTab.illust.rawValue: return illustItems.count
            case PrimaryTab.manga.rawValue: return mangaItems.count
            case PrimaryTab.novels.rawValue: return novelsItems.count
            case PrimaryTab.bookmarks.rawValue: return bookmarkItems.count
            default: return 0
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let sec = Section(rawValue: indexPath.section) else { return UICollectionViewCell() }
        switch sec {
        case .header:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ProfileHeaderCell.reuseIdentifier,
                for: indexPath
            ) as! ProfileHeaderCell
            configureHeaderCell(cell)
            return cell

        case .content:
            if primaryTab == PrimaryTab.novels.rawValue {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: ProfileNovelCell.reuseIdentifier,
                    for: indexPath
                ) as! ProfileNovelCell
                if novelsItems.indices.contains(indexPath.item) {
                    let novel = novelsItems[indexPath.item]
                    cell.configure(with: novel, nsfwMode: NovelContentFilter.coverMaskMode(for: novel))
                }
                return cell
            }

            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
                for: indexPath
            ) as! ArtworkGridCell
            let items = activeArtworks
            if items.indices.contains(indexPath.item) {
                let item = items[indexPath.item]
                cell.configure(
                    with: item,
                    config: config,
                    onToggleBookmark: { [weak self] in
                        self?.toggleArtworkBookmark(id: item.id, isPrivate: false)
                    },
                    onPrivateBookmark: { [weak self] in
                        self?.toggleArtworkBookmark(id: item.id, isPrivate: true, showPrivateTip: true)
                    }
                )
            }
            return cell
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if navigationController?.isPerformingEdgeSwipeBack == true || isPerformingEdgeSwipeBack {
            return false
        }
        return true
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard navigationController?.isPerformingEdgeSwipeBack != true,
              !isPerformingEdgeSwipeBack else { return }
        guard Section(rawValue: indexPath.section) == .content else { return }

        if primaryTab == PrimaryTab.novels.rawValue {
            guard novelsItems.indices.contains(indexPath.item) else { return }
            openNovel(novelsItems[indexPath.item])
            return
        }

        let items = activeArtworks
        guard items.indices.contains(indexPath.item),
              presentedViewController == nil, !isBeingDismissed, transitionCoordinator == nil else { return }
        let pager = ArtworkPagerViewController(
            items: items,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: self
        )
        pager.onBookmarkChanged = { [weak self] id, bookmarked in
            self?.applyArtworkBookmarkUpdate(id: id, isBookmarked: bookmarked, animated: false)
        }
        pager.modalPresentationStyle = .fullScreen
        let options = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard Section(rawValue: indexPath.section) == .content else {
            return nil
        }
        if primaryTab == PrimaryTab.novels.rawValue {
            return nil
        }
        let items = activeArtworks
        guard items.indices.contains(indexPath.item) else { return nil }
        let item = items[indexPath.item]
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onBookmark: { [weak self] isPrivate in
                self?.toggleArtworkBookmark(id: item.id, isPrivate: isPrivate, showPrivateTip: isPrivate)
            },
            onMuteWork: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteWork(id: item.id)
                    guard let self else { return }
                    self.illustItems.removeAll { $0.id == item.id }
                    self.mangaItems.removeAll { $0.id == item.id }
                    self.bookmarkItems.removeAll { $0.id == item.id }
                    self.waterfallLayout.invalidateLayout()
                    self.collectionView.reloadData()
                    self.activePager?.updateItems(self.activeArtworks)
                    self.updateContentStatusViews()
                }
            },
            onMuteAuthor: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                    guard let self else { return }
                    if item.authorId == self.userId {
                        self.handleBack()
                    } else {
                        self.illustItems.removeAll { $0.authorId == item.authorId }
                        self.mangaItems.removeAll { $0.authorId == item.authorId }
                        self.bookmarkItems.removeAll { $0.authorId == item.authorId }
                        self.waterfallLayout.invalidateLayout()
                        self.collectionView.reloadData()
                        self.activePager?.updateItems(self.activeArtworks)
                        self.updateContentStatusViews()
                    }
                }
            }
        )
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        guard Section(rawValue: indexPath.section) == .content else { return }
        switch primaryTab {
        case PrimaryTab.illust.rawValue where !illustItems.isEmpty && indexPath.item >= max(illustItems.count - 6, 0):
            fetchWorks(isManga: false, reset: false)
        case PrimaryTab.manga.rawValue where !mangaItems.isEmpty && indexPath.item >= max(mangaItems.count - 6, 0):
            fetchWorks(isManga: true, reset: false)
        case PrimaryTab.novels.rawValue where !novelsItems.isEmpty && indexPath.item >= max(novelsItems.count - 4, 0):
            fetchNovels(reset: false)
        case PrimaryTab.bookmarks.rawValue where !bookmarkItems.isEmpty && indexPath.item >= max(bookmarkItems.count - 6, 0):
            fetchBookmarks(reset: false)
        default:
            break
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let y = scrollView.contentOffset.y
        updatePinnedBarForCurrentScroll(animated: true)
        updateStatusViewsPosition()

        let minY = -scrollView.adjustedContentInset.top
        let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let scrollableRange = maxY - minY
        let step = y - lastScrollY

        // 用户决策：收藏界面的「公开 / 非公开」直达胶囊上滑浏览时消失，一旦下滑一下或在顶部、回顶部时重新展示。
        if primaryTab == PrimaryTab.bookmarks.rawValue {
            let isPullRefreshing = scrollView.refreshControl?.isRefreshing == true
            if scrollableRange <= 60 {
                // Short list that fits within viewport: keep the bookmark floating bar visible.
                lastScrollY = minY
                bookmarkScrollAnchorY = minY
                bookmarkScrollDirection = 0
                setBookmarkFloatingBarHidden(false, animated: true)
            } else if y <= minY + 24 || (isPullRefreshing && y <= minY + 64) {
                let clampedY = max(y, minY)
                lastScrollY = clampedY
                bookmarkScrollAnchorY = clampedY
                bookmarkScrollDirection = 0
                setBookmarkFloatingBarHidden(false, animated: true)
            } else if y >= maxY - 4 {
                // Bottom rubber-band bounce: pin anchor to maxY so bounce-back never flickers the floating bar.
                lastScrollY = maxY
                bookmarkScrollAnchorY = maxY
                bookmarkScrollDirection = 0
            } else {
                lastScrollY = y
                if step > 0.2 {
                    if bookmarkScrollDirection != 1 {
                        bookmarkScrollDirection = 1
                        bookmarkScrollAnchorY = y - step
                    }
                    if y - bookmarkScrollAnchorY > 18, y > minY + 48 {
                        bookmarkScrollAnchorY = y
                        setBookmarkFloatingBarHidden(true, animated: true)
                    }
                } else if step < -0.2 {
                    if bookmarkScrollDirection != -1 {
                        bookmarkScrollDirection = -1
                        bookmarkScrollAnchorY = y - step
                    }
                    if bookmarkScrollAnchorY - y > 10, y < maxY - 12 {
                        bookmarkScrollAnchorY = y
                        setBookmarkFloatingBarHidden(false, animated: true)
                    }
                }
            }
        } else {
            lastScrollY = y
        }

        let scrolled = y + scrollView.adjustedContentInset.top
        if scrolled > 0 {
            let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
            if remaining < 600 {
                triggerPaginationIfNeeded()
            }
        }
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        lastScrollY = scrollView.contentOffset.y
        bookmarkScrollAnchorY = lastScrollY
        bookmarkScrollDirection = 0
        if primaryTab == PrimaryTab.bookmarks.rawValue {
            setBookmarkFloatingBarHidden(false, animated: true)
        }
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        guard let sec = Section(rawValue: section) else { return 1 }
        if sec == .header { return 1 }
        if primaryTab == PrimaryTab.novels.rawValue {
            return (UIDevice.current.isPadOrMac && collectionView.bounds.width >= 680) ? 2 : 1
        }
        return max(1, config.columns)
    }

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard let sec = Section(rawValue: indexPath.section) else { return 200 }
        switch sec {
        case .header:
            return ProfileHeaderCell.preferredHeight(forWidth: width)
        case .content:
            if primaryTab == PrimaryTab.novels.rawValue {
                return ProfileNovelCell.preferredHeight
            }
            let items = activeArtworks
            guard items.indices.contains(indexPath.item) else { return width }
            return ArtworkGridCell.preferredHeight(for: items[indexPath.item], width: width, pureImageMode: config.pureImageMode)
        }
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window, collectionView.window === win,
              let idx = activeArtworks.firstIndex(where: { $0.id == id }) else { return nil }
        let section = Section.content.rawValue
        guard collectionView.numberOfSections > section, idx < collectionView.numberOfItems(inSection: section) else { return nil }
        let indexPath = IndexPath(item: idx, section: section)
        if let cell = collectionView.cellForItem(at: indexPath) as? ArtworkGridCell,
           let valid = PixAPZoomTransitionValidator.validSourceView(cell.transitionImageView, in: win) { return valid }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return PixAPZoomTransitionValidator.validSourceView((collectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView, in: win)
    }

    func requestMoreArtworksForPager() {
        switch primaryTab {
        case PrimaryTab.illust.rawValue:
            fetchWorks(isManga: false, reset: false)
        case PrimaryTab.manga.rawValue:
            fetchWorks(isManga: true, reset: false)
        case PrimaryTab.bookmarks.rawValue:
            fetchBookmarks(reset: false)
        default:
            break
        }
    }

    #if targetEnvironment(simulator)
    func selectDemoTab(_ index: Int) {
        loadViewIfNeeded()
        switchPrimaryTab(to: index)
    }

    func openDemoDetailSheet() {
        loadViewIfNeeded()
        presentProfileDetailSheet()
    }

    func scrollDemo(to offsetY: CGFloat, reverseStep: CGFloat? = nil) {
        loadViewIfNeeded()
        view.layoutIfNeeded()
        collectionView.setContentOffset(CGPoint(x: 0, y: offsetY), animated: false)
        scrollViewDidScroll(collectionView)
        if let reverseStep {
            let nextY = max(-collectionView.adjustedContentInset.top, offsetY - reverseStep)
            collectionView.setContentOffset(CGPoint(x: 0, y: nextY), animated: false)
            scrollViewDidScroll(collectionView)
        }
    }
    #endif
}

private extension UserProfileSnapshot {
    func withFollowed(_ followed: Bool) -> UserProfileSnapshot {
        UserProfileSnapshot(
            id: id,
            name: name,
            account: account,
            avatarPath: avatarPath,
            avatarUrl: avatarUrl,
            bannerPath: bannerPath,
            bannerUrl: bannerUrl,
            isFollowed: followed,
            isMe: isMe,
            comment: comment,
            webpage: webpage,
            twitterUrl: twitterUrl,
            region: region,
            totalFollowUsers: totalFollowUsers,
            totalIllusts: totalIllusts,
            totalManga: totalManga,
            totalNovels: totalNovels,
            config: config,
            works: works,
            worksNextUrl: worksNextUrl,
            bookmarks: bookmarks,
            bookmarksNextUrl: bookmarksNextUrl
        )
    }
}
