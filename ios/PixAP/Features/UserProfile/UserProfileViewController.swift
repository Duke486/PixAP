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
    private let waterfallLayout = WaterfallLayout()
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

    // Floating top bar (3 uniform 44x44 circular Liquid Glass buttons)
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)

    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let pinnedSegmented = LiquidGlassSegmentedControl(
        items: PrimaryTab.titles(language: PixAPRuntime.shared.settings.language)
    )
    private var isShowingPinnedSegmented = false
    private var isNarrowTopBarLayout = false
    private var pinnedTrailingToShareConstraint: NSLayoutConstraint?
    private var pinnedTrailingToMoreConstraint: NSLayoutConstraint?

    // 用户决策：收藏界面的「公开 / 非公开」直达胶囊（及收藏标签筛选）以底部悬浮液态玻璃条呈现，
    // 上滑浏览时消失，一旦轻微下滑、位于顶部或回到顶部时重新展示。
    private let bookmarkFloatingBar = UIStackView()
    private let bookmarkRestrictControl = LiquidGlassSegmentedControl(items: [
        PixAPL10n.text("public", language: PixAPRuntime.shared.settings.language, fallback: "公开"),
        PixAPL10n.text("private", language: PixAPRuntime.shared.settings.language, fallback: "非公开"),
    ])
    private let bookmarkTagButton = UIButton(type: .system)
    private var bookmarkFloatingBarHidden = false
    private var lastScrollY: CGFloat = 0
    private var bookmarkScrollAnchorY: CGFloat = 0
    private var bookmarkScrollDirection: Int = 0

    private var profile: UserProfileSnapshot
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
    private var novelsItems: [PixivNovel] = []
    private var novelsNextUrl: String?
    private var isLoadingMoreNovels = false
    private var novelsLoaded = false
    private var novelsGeneration = 0

    private var config: FeedDisplayConfig
    private weak var activePager: ArtworkPagerViewController?
    private weak var activeDetailSheet: ProfileDetailSheetViewController?
    private var translatedBio: String?
    private var showingOriginalBio = false
    private var bioTranslationHandle: TranslationHandle?
    private var lastTranslatedBioSource = ""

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
        initialFollowed: Bool? = nil
    ) {
        self.userId = userId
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
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)

        fetchProfile()
    }

    private var pendingCoreRefetch = false

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        configureEdgeSwipeBack()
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
        bioTranslationHandle?.cancel()
        bioTranslationHandle = nil
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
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
        collectionView.reloadData()
    }

    private func configureEdgeSwipeBack() {
        if let nav = navigationController {
            nav.setNavigationBarHidden(true, animated: false)
            nav.enableSystemEdgeSwipeBack()
        } else {
            enableModalEdgeSwipeBack()
        }
    }

    private func buildCollectionView() {
        let pad = UIDevice.current.isPadOrMac
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = pad ? 3 : 2
        waterfallLayout.columnSpacing = pad ? 14 : 10
        waterfallLayout.rowSpacing = pad ? 14 : 10
        waterfallLayout.sectionInsets = UIEdgeInsets(top: 0, left: pad ? 16 : 12, bottom: 14, right: pad ? 16 : 12)
        applyWaterfallHorizontalInsets()

        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self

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
        let side: CGFloat = pad ? 16 : 12
        let spacing: CGFloat = pad ? 14 : 10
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
        guard isViewLoaded, view.bounds.height > 0 else { return }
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
        contentErrorRetryButton.applyLiquidGlassButtonStyle()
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

        configureCircleGlassButton(
            backButton,
            symbol: "chevron.backward",
            label: PixAPL10n.text("back", language: lang, fallback: "返回")
        )
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)

        configureCircleGlassButton(
            shareButton,
            symbol: "square.and.arrow.up",
            label: PixAPL10n.text("share", language: lang, fallback: "分享")
        )
        shareButton.addTarget(self, action: #selector(handleShare), for: .touchUpInside)

        configureCircleGlassButton(
            moreButton,
            symbol: "ellipsis",
            label: PixAPL10n.text("more", language: lang, fallback: "更多")
        )
        moreButton.showsMenuAsPrimaryAction = true
        rebuildMoreMenu()

        let initialNarrow = view.bounds.width > 0 ? (view.bounds.width < 440) : !UIDevice.current.isPadOrMac
        isNarrowTopBarLayout = initialNarrow
        pinnedSegmented.translatesAutoresizingMaskIntoConstraints = false
        pinnedSegmented.preferredControlHeight = 38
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
        topBar.addSubview(shareButton)
        topBar.addSubview(moreButton)

        let safe = view.safeAreaLayoutGuide
        let pinnedCenterX = pinnedSegmented.centerXAnchor.constraint(equalTo: topBar.centerXAnchor)
        pinnedCenterX.priority = .defaultLow
        let trailingToShare = pinnedSegmented.trailingAnchor.constraint(lessThanOrEqualTo: shareButton.leadingAnchor, constant: -6)
        let trailingToMore = pinnedSegmented.trailingAnchor.constraint(lessThanOrEqualTo: moreButton.leadingAnchor, constant: -6)
        pinnedTrailingToShareConstraint = trailingToShare
        pinnedTrailingToMoreConstraint = trailingToMore
        trailingToShare.isActive = !initialNarrow
        trailingToMore.isActive = initialNarrow

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            moreButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            moreButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 44),
            moreButton.heightAnchor.constraint(equalToConstant: 44),

            shareButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -8),
            shareButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            shareButton.widthAnchor.constraint(equalToConstant: 44),
            shareButton.heightAnchor.constraint(equalToConstant: 44),

            pinnedSegmented.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            pinnedSegmented.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 6),
            pinnedCenterX,
            pinnedSegmented.heightAnchor.constraint(equalToConstant: 38),
        ])
    }

    private func updateTopBarLayoutForCurrentWidth() {
        let width = view.bounds.width
        let narrow = width > 0 ? (width < 440) : !UIDevice.current.isPadOrMac
        let changed = narrow != isNarrowTopBarLayout
        isNarrowTopBarLayout = narrow

        pinnedTrailingToShareConstraint?.isActive = !narrow
        pinnedTrailingToMoreConstraint?.isActive = narrow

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
        let shouldHideShare = showPinned && isNarrowTopBarLayout

        if showPinned {
            pinnedSegmented.isHidden = false
        }
        if !shouldHideShare {
            shareButton.isHidden = false
        }
        pinnedSegmented.isUserInteractionEnabled = showPinned
        shareButton.isUserInteractionEnabled = !shouldHideShare

        let changes = {
            self.pinnedSegmented.alpha = showPinned ? 1 : 0
            self.shareButton.alpha = shouldHideShare ? 0 : 1
            self.shareButton.transform = shouldHideShare
                ? CGAffineTransform(scaleX: 0.85, y: 0.85)
                : .identity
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
                if self.isShowingPinnedSegmented && self.isNarrowTopBarLayout {
                    self.shareButton.isHidden = true
                }
            }
        } else {
            changes()
            pinnedSegmented.isHidden = !showPinned
            shareButton.isHidden = shouldHideShare
        }
    }

    private func configureCircleGlassButton(_ button: UIButton, symbol: String, label: String) {
        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        cfg.baseForegroundColor = .label
        cfg.contentInsets = .zero
        button.configuration = cfg
        button.applyLiquidGlassButtonStyle()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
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
        bookmarkRestrictControl.preferredControlHeight = 38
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
            bookmarkFloatingBar.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 16),
            bookmarkFloatingBar.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -16),
            bookmarkRestrictControl.heightAnchor.constraint(equalToConstant: 38),
            bookmarkTagButton.heightAnchor.constraint(equalToConstant: 38),
        ])

        updateBookmarkFloatingBarContent()
    }

    private func updateBookmarkFloatingBarContent() {
        let lang = PixAPRuntime.shared.settings.language
        let restrictTitles = [
            PixAPL10n.text("public", language: lang, fallback: "公开"),
            PixAPL10n.text("private", language: lang, fallback: "非公开"),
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
        bookmarkTagButton.applyLiquidGlassButtonStyle()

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
        collectionView.reloadData()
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

    private func rebuildMoreMenu() {
        let lang = PixAPRuntime.shared.settings.language
        let isMe = profile.isMe
        let viewDetail = UIAction(
            title: PixAPL10n.text("profile_detail_title", language: lang, fallback: "画师详情"),
            image: UIImage(systemName: "person.text.rectangle")
        ) { [weak self] _ in
            self?.presentProfileDetailSheet()
        }
        let shareAction = UIAction(
            title: PixAPL10n.text("share", language: lang, fallback: "分享"),
            image: UIImage(systemName: "square.and.arrow.up")
        ) { [weak self] _ in
            self?.handleShare()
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

        var children: [UIMenuElement] = [viewDetail, shareAction]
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
            guard let self else { return }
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
            self.triggerBioTranslationIfNeeded()
            self.activeDetailSheet?.updateProfile(
                self.profile,
                translatedBio: self.translatedBio,
                showingOriginal: self.showingOriginalBio,
                animated: false
            )
            self.waterfallLayout.defaultColumns = max(1, decoded.config.columns)
            self.waterfallLayout.invalidateLayout()
            self.collectionView.reloadData()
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
                if reset {
                    self.mangaItems = page.items
                } else {
                    let seen = Set(self.mangaItems.map(\.id))
                    self.mangaItems.append(contentsOf: page.items.filter { !seen.contains($0.id) })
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
                if reset {
                    self.illustItems = page.items
                } else {
                    let seen = Set(self.illustItems.map(\.id))
                    self.illustItems.append(contentsOf: page.items.filter { !seen.contains($0.id) })
                }
            }
            if self.primaryTab == targetTab {
                self.waterfallLayout.invalidateLayout()
                self.collectionView.reloadData()
                self.activePager?.updateItems(self.activeArtworks)
                self.updateContentStatusViews()
            }
        }
    }

    private func fetchBookmarks(reset: Bool) {
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        let tag = selectedBookmarkTag
        let uid = userId
        let bookmarksTab = PrimaryTab.bookmarks.rawValue
        if reset {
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
            if reset {
                self.bookmarkItems = page.items
            } else {
                let seen = Set(self.bookmarkItems.map(\.id))
                self.bookmarkItems.append(contentsOf: page.items.filter { !seen.contains($0.id) })
            }
            if self.primaryTab == bookmarksTab {
                self.waterfallLayout.invalidateLayout()
                self.collectionView.reloadData()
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
                self.isLoadingMoreNovels = false
                self.tabErrors[novelsTab] = nil
                self.novelsLoaded = true
                self.novelsNextUrl = resp.nextUrl
                if reset {
                    self.novelsItems = resp.novels
                } else {
                    let seen = Set(self.novelsItems.map(\.id))
                    self.novelsItems.append(contentsOf: resp.novels.filter { !seen.contains($0.id) })
                }
                if self.primaryTab == novelsTab {
                    self.waterfallLayout.invalidateLayout()
                    self.collectionView.reloadData()
                    self.updateContentStatusViews()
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
        guard rawBio != lastTranslatedBioSource else { return }
        lastTranslatedBioSource = rawBio
        bioTranslationHandle?.cancel()
        bioTranslationHandle = TranslationService.shared.translateLongText(
            text: rawBio,
            context: .none
        ) { [weak self] translated, fromCache, _ in
            guard let self, self.profile.comment.trimmingCharacters(in: .whitespacesAndNewlines) == rawBio else { return }
            self.translatedBio = translated
            self.collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
            self.activeDetailSheet?.updateProfile(
                self.profile,
                translatedBio: translated,
                showingOriginal: self.showingOriginalBio,
                animated: !fromCache
            )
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
                self.collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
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

    @objc private func handleBack() {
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
            let anchor: UIView = (shareButton.isHidden || shareButton.alpha < 0.05) ? moreButton : shareButton
            pop.sourceView = anchor
            pop.sourceRect = anchor.bounds
        }
        present(vc, animated: true)
    }

    @objc private func handlePinnedSegmentChanged() {
        switchPrimaryTab(to: pinnedSegmented.selectedSegmentIndex)
    }

    private func switchPrimaryTab(to idx: Int) {
        guard idx != primaryTab else { return }
        primaryTab = idx
        pinnedSegmented.selectedSegmentIndex = idx
        PixAPHaptics.selection()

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
        collectionView.reloadData()
        updateContentStatusViews()
        syncBookmarkFloatingBarVisibility(animated: true, forceReveal: idx == PrimaryTab.bookmarks.rawValue)
    }

    private func toggleFollow(isPrivate: Bool = false) {
        guard !profile.isMe else { return }
        let previousFollowed = profile.isFollowed
        let nextFollowed = isPrivate ? true : !previousFollowed
        profile = profile.withFollowed(nextFollowed)
        PixAPHaptics.selection()
        collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
        let uid = userId
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await NativeCoreService.shared.followAuthorWithResult(
                id: uid,
                follow: nextFollowed,
                isPrivate: isPrivate
            )
            if !ok {
                self.profile = self.profile.withFollowed(previousFollowed)
                self.collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
        }
    }

    private func toggleArtworkBookmark(id: Int, isPrivate: Bool) {
        let existingItem = illustItems.first(where: { $0.id == id })
            ?? mangaItems.first(where: { $0.id == id })
            ?? bookmarkItems.first(where: { $0.id == id })
        guard let existingItem else { return }
        let previousBookmarked = existingItem.isBookmarked
        let nextState = isPrivate ? true : !previousBookmarked

        applyArtworkBookmarkUpdate(id: id, isBookmarked: nextState)

        Task { @MainActor [weak self] in
            guard let self else { return }
            let actual: Bool?
            if isPrivate {
                let ok = await NativeCoreService.shared.setArtworkBookmarked(
                    id: id,
                    bookmarked: true,
                    isPrivate: true
                )
                actual = ok ? true : nil
            } else {
                actual = await NativeCoreService.shared.toggleArtworkBookmark(
                    id: id,
                    currentlyBookmarked: previousBookmarked
                )
            }
            if let actual {
                self.applyArtworkBookmarkUpdate(id: id, isBookmarked: actual)
            } else {
                self.applyArtworkBookmarkUpdate(id: id, isBookmarked: previousBookmarked)
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
        }
    }

    private func applyArtworkBookmarkUpdate(id: Int, isBookmarked: Bool) {
        func patch(_ list: inout [ArtworkCardItem]) -> Bool {
            guard let idx = list.firstIndex(where: { $0.id == id }) else { return false }
            list[idx] = list[idx].withBookmarked(isBookmarked)
            return true
        }
        let changedIllust = patch(&illustItems)
        let changedManga = patch(&mangaItems)
        let changedBookmarks = patch(&bookmarkItems)
        let needsReload = (primaryTab == PrimaryTab.illust.rawValue && changedIllust)
            || (primaryTab == PrimaryTab.manga.rawValue && changedManga)
            || (primaryTab == PrimaryTab.bookmarks.rawValue && changedBookmarks)
        if needsReload {
            collectionView.reloadData()
            activePager?.updateItems(activeArtworks)
        }
    }

    private func openExternalLink(_ rawURL: String, from presenter: UIViewController? = nil) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalized) else { return }
        PixAPHaptics.impact(.light)
        let scheme = url.scheme?.lowercased()
        if scheme == "http" || scheme == "https" {
            let safari = SFSafariViewController(url: url)
            safari.modalPresentationStyle = .pageSheet
            (presenter ?? self).present(safari, animated: true)
        } else {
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

    private func openNovel(_ novel: PixivNovel) {
        let reader = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel)
        if let nav = navigationController {
            nav.pushViewController(reader, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: reader)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .fullScreen
            nav.enableSystemEdgeSwipeBack()
            present(nav, animated: true)
        }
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
            let effectiveBioPreview: String = {
                if !showingOriginalBio,
                   TranslationService.shared.isFeatureAvailable,
                   let tr = translatedBio, !tr.isEmpty {
                    return tr
                }
                return profile.comment
            }()
            cell.configure(
                profile: profile,
                bioPreviewText: effectiveBioPreview,
                primaryTab: primaryTab,
                onSelectPrimary: { [weak self] idx in
                    self?.switchPrimaryTab(to: idx)
                },
                onToggleFollow: { [weak self] in
                    self?.toggleFollow()
                },
                onTapFollowing: { [weak self] in
                    self?.openFollowingList()
                },
                onTapDetail: { [weak self] in
                    self?.presentProfileDetailSheet()
                }
            )
            return cell

        case .content:
            if primaryTab == PrimaryTab.novels.rawValue {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: ProfileNovelCell.reuseIdentifier,
                    for: indexPath
                ) as! ProfileNovelCell
                if novelsItems.indices.contains(indexPath.item) {
                    cell.configure(with: novelsItems[indexPath.item], nsfwMode: config.effectiveNsfwMode)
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
                cell.configure(with: item, config: config) { [weak self] in
                    self?.toggleArtworkBookmark(id: item.id, isPrivate: false)
                }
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
        guard items.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: items,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: self
        )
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
        guard Section(rawValue: indexPath.section) == .content,
              primaryTab != PrimaryTab.novels.rawValue else {
            return nil
        }
        let items = activeArtworks
        guard items.indices.contains(indexPath.item) else { return nil }
        let item = items[indexPath.item]
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onBookmark: { [weak self] isPrivate in
                self?.toggleArtworkBookmark(id: item.id, isPrivate: isPrivate)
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
        let step = y - lastScrollY
        lastScrollY = y

        // 用户决策：收藏界面的「公开 / 非公开」直达胶囊上滑浏览时消失，一旦下滑一下或在顶部、回顶部时重新展示。
        if primaryTab == PrimaryTab.bookmarks.rawValue {
            if y <= minY + 24 {
                bookmarkScrollAnchorY = y
                bookmarkScrollDirection = 0
                setBookmarkFloatingBarHidden(false, animated: true)
            } else if step > 0.2 {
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
        let items = activeArtworks
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: idx, section: Section.content.rawValue)
        if let cell = collectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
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

    #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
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

// MARK: - Profile Header Cell (Centered maxWidth = 720pt on iPad — #17)

private final class ProfileBioDetailButton: UIControl {
    let previewLabel = UILabel()
    let detailLabel = UILabel()
    let chevronView = UIImageView()
    private let stack = UIStackView()

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.55 : 1.0
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        previewLabel.font = .preferredFont(forTextStyle: .caption1)
        previewLabel.adjustsFontForContentSizeCategory = true
        previewLabel.textColor = .secondaryLabel
        previewLabel.numberOfLines = 1
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .medium))
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = .tintColor
        detailLabel.setContentHuggingPriority(.required, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        chevronView.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        )
        chevronView.tintColor = .tintColor
        chevronView.contentMode = .scaleAspectFit
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let trailingGroup = UIStackView(arrangedSubviews: [detailLabel, chevronView])
        trailingGroup.axis = .horizontal
        trailingGroup.alignment = .center
        trailingGroup.spacing = 2
        trailingGroup.isUserInteractionEnabled = false
        trailingGroup.setContentHuggingPriority(.required, for: .horizontal)
        trailingGroup.setContentCompressionResistancePriority(.required, for: .horizontal)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(previewLabel)
        stack.addArrangedSubview(trailingGroup)
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class ProfileHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "ProfileHeaderCell"

    static func preferredHeight(forWidth _: CGFloat = 0) -> CGFloat {
        let isPad = UIDevice.current.isPadOrMac
        let bannerHeight: CGFloat = isPad ? 172 : 154
        let nameFont = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 21, weight: .bold))
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1)
        let bioDetailFont = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .medium))

        let nameHeight = ceil(nameFont.lineHeight)
        let statsHeight = max(22, ceil(captionFont.lineHeight) + 6)
        let bioHeight = max(24, ceil(max(captionFont.lineHeight, bioDetailFont.lineHeight)) + 4)

        let computed = 8 // banner top margin
            + bannerHeight
            + 39 // lower half of 78pt avatarContainer
            + 4 + nameHeight
            + 2 + statsHeight
            + 3 + bioHeight
            + 12 + 38 // primaryControl spacing + height
            + 8 // bottom breathing margin

        let minimumHeight: CGFloat = isPad ? 364 : 334
        return max(minimumHeight, computed)
    }

    private let centeredColumn = UIView()
    private let bannerPlaceholder = UIView()
    private let bannerImageView = UIImageView()
    private let avatarContainer = UIView()
    private let avatarImageView = UIImageView()
    private let nameLabel = UILabel()
    private let statsStack = UIStackView()
    private let idLabel = UILabel()
    private let dot1Label = UILabel()
    private let followingButton = UIButton(type: .system)
    private let dot2Label = UILabel()
    private let worksCountLabel = UILabel()
    // 用户决策：画师详情以小字入口放在作者信息卡内，点击弹窗显示完整详情。
    private let bioDetailButton = ProfileBioDetailButton()
    private let followButton = UIButton(type: .system)

    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    // 用户决策：主 Tab 为「插画 / 漫画 / 小说 / 收藏」，消除二次嵌套胶囊。
    private let primaryControl = LiquidGlassSegmentedControl(
        items: [
            PixAPL10n.text("illust", language: PixAPRuntime.shared.settings.language, fallback: "插画"),
            PixAPL10n.text("manga", language: PixAPRuntime.shared.settings.language, fallback: "漫画"),
            PixAPL10n.text("novel", language: PixAPRuntime.shared.settings.language, fallback: "小说"),
            PixAPL10n.text("bookmark", language: PixAPRuntime.shared.settings.language, fallback: "收藏"),
        ]
    )

    private var bannerToken: UUID?
    private var avatarToken: UUID?
    private var onSelectPrimary: ((Int) -> Void)?
    private var onToggleFollow: (() -> Void)?
    private var onTapFollowing: (() -> Void)?
    private var onTapDetail: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(bannerToken)
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        bannerToken = nil
        avatarToken = nil
    }

    func configure(
        profile: UserProfileSnapshot,
        bioPreviewText: String,
        primaryTab: Int,
        onSelectPrimary: @escaping (Int) -> Void,
        onToggleFollow: @escaping () -> Void,
        onTapFollowing: @escaping () -> Void,
        onTapDetail: @escaping () -> Void
    ) {
        self.onSelectPrimary = onSelectPrimary
        self.onToggleFollow = onToggleFollow
        self.onTapFollowing = onTapFollowing
        self.onTapDetail = onTapDetail

        let lang = PixAPRuntime.shared.settings.language
        nameLabel.text = profile.name

        idLabel.text = "ID \(profile.id)"
        let totalWorks = profile.totalIllusts + profile.totalManga
        let hasStats = totalWorks > 0 || profile.totalFollowUsers > 0 || profile.totalNovels > 0
        dot1Label.isHidden = !hasStats
        followingButton.isHidden = !hasStats
        dot2Label.isHidden = !hasStats
        worksCountLabel.isHidden = !hasStats

        if hasStats {
            let followText = String(
                format: PixAPL10n.text("profile_stat_following_format", language: lang, fallback: "关注 %d"),
                profile.totalFollowUsers
            )
            var fCfg = UIButton.Configuration.plain()
            fCfg.title = followText
            fCfg.image = UIImage(
                systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
            )
            fCfg.imagePlacement = .trailing
            fCfg.imagePadding = 2
            fCfg.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 2)
            fCfg.baseForegroundColor = .tintColor
            fCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .preferredFont(forTextStyle: .caption1)
                return out
            }
            followingButton.configuration = fCfg

            var worksSummary = String(
                format: PixAPL10n.text("profile_stat_works_format", language: lang, fallback: "作品 %d"),
                totalWorks
            )
            if profile.totalNovels > 0 {
                let novelPart = String(
                    format: PixAPL10n.text("profile_stat_novels_format", language: lang, fallback: "小说 %d"),
                    profile.totalNovels
                )
                worksSummary += " · " + novelPart
            }
            worksCountLabel.text = worksSummary
        }

        // Small-text bio preview + "详情 ›" inside the author info block
        let collapsedBio = bioPreviewText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let fallbackPreviewParts = [
            profile.account.isEmpty ? nil : "@\(profile.account)",
            profile.region?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
        ].compactMap { $0 }
        let preview = !collapsedBio.isEmpty ? collapsedBio : fallbackPreviewParts.joined(separator: " · ")

        bioDetailButton.previewLabel.text = preview
        bioDetailButton.previewLabel.isHidden = preview.isEmpty
        let detailWord = preview.isEmpty
            ? PixAPL10n.text("profile_detail_title", language: lang, fallback: "画师详情")
            : PixAPL10n.text("profile_tab_about", language: lang, fallback: "详情")
        bioDetailButton.detailLabel.text = detailWord
        bioDetailButton.accessibilityLabel = PixAPL10n.text("profile_detail_title", language: lang, fallback: "画师详情")
        bioDetailButton.accessibilityIdentifier = "profile-header-detail-button"

        followButton.isHidden = profile.isMe
        var followCfg: UIButton.Configuration
        if profile.isFollowed {
            followCfg = UIButton.Configuration.glass()
            followCfg.baseForegroundColor = .secondaryLabel
            followCfg.title = PixAPL10n.text("followed", language: lang, fallback: "已关注")
        } else {
            followCfg = UIButton.Configuration.prominentGlass()
            followCfg.baseBackgroundColor = .systemBlue
            followCfg.baseForegroundColor = .white
            followCfg.title = PixAPL10n.text("follow", language: lang, fallback: "关注")
        }
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
        followCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        followButton.configuration = followCfg

        let primaryTitles = [
            PixAPL10n.text("illust", language: lang, fallback: "插画"),
            PixAPL10n.text("manga", language: lang, fallback: "漫画"),
            PixAPL10n.text("novel", language: lang, fallback: "小说"),
            PixAPL10n.text("bookmark", language: lang, fallback: "收藏"),
        ]
        if primaryControl.titles != primaryTitles {
            primaryControl.configure(titles: primaryTitles, selectedIndex: primaryTab)
        } else {
            primaryControl.setSelectedIndex(primaryTab, animated: false)
            primaryControl.setNeedsLayout()
        }

        NativeArtworkImageLoader.shared.cancel(bannerToken)
        bannerToken = nil
        if let cachedBanner = NativeArtworkImageLoader.shared.cachedImage(path: profile.bannerPath, url: profile.bannerUrl) {
            bannerImageView.setArtworkImage(cachedBanner, animated: false)
        } else {
            bannerImageView.image = nil
            bannerImageView.alpha = 0
            bannerToken = NativeArtworkImageLoader.shared.loadImage(
                path: profile.bannerPath,
                url: profile.bannerUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.bannerImageView.setArtworkImage(img, animated: true)
            }
        }

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        let avatarUrl = profile.avatarUrl.isEmpty ? nil : profile.avatarUrl
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(path: profile.avatarPath, url: avatarUrl) {
            avatarImageView.setArtworkImage(cachedAvatar, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: profile.avatarPath,
                url: avatarUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.avatarImageView.setArtworkImage(img, animated: true)
            }
        }
    }

    private func buildView() {
        contentView.backgroundColor = .clear
        let isPad = UIDevice.current.isPadOrMac

        centeredColumn.backgroundColor = .clear
        centeredColumn.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(centeredColumn)

        bannerPlaceholder.backgroundColor = .tertiarySystemFill
        bannerPlaceholder.layer.cornerRadius = isPad ? 22 : 18
        bannerPlaceholder.layer.cornerCurve = .continuous
        bannerPlaceholder.clipsToBounds = true
        bannerPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        centeredColumn.addSubview(bannerPlaceholder)

        bannerImageView.translatesAutoresizingMaskIntoConstraints = false
        bannerImageView.contentMode = .scaleAspectFill
        bannerImageView.clipsToBounds = true
        bannerImageView.backgroundColor = .clear
        bannerPlaceholder.addSubview(bannerImageView)

        avatarContainer.translatesAutoresizingMaskIntoConstraints = false
        avatarContainer.backgroundColor = .pixapGroupedBackground
        avatarContainer.layer.cornerRadius = 39
        centeredColumn.addSubview(avatarContainer)

        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.backgroundColor = .tertiarySystemFill
        avatarImageView.tintColor = .tertiaryLabel
        avatarImageView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarImageView.layer.cornerRadius = 35
        avatarImageView.clipsToBounds = true
        avatarContainer.addSubview(avatarImageView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 21, weight: .bold))
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 1
        centeredColumn.addSubview(nameLabel)

        idLabel.font = .preferredFont(forTextStyle: .caption1)
        idLabel.adjustsFontForContentSizeCategory = true
        idLabel.textColor = .secondaryLabel
        idLabel.setContentHuggingPriority(.required, for: .horizontal)

        dot1Label.text = "·"
        dot1Label.font = .preferredFont(forTextStyle: .caption1)
        dot1Label.adjustsFontForContentSizeCategory = true
        dot1Label.textColor = .tertiaryLabel

        followingButton.addTarget(self, action: #selector(tapFollowing), for: .touchUpInside)
        followingButton.setContentHuggingPriority(.required, for: .horizontal)

        dot2Label.text = "·"
        dot2Label.font = .preferredFont(forTextStyle: .caption1)
        dot2Label.adjustsFontForContentSizeCategory = true
        dot2Label.textColor = .tertiaryLabel

        worksCountLabel.font = .preferredFont(forTextStyle: .caption1)
        worksCountLabel.adjustsFontForContentSizeCategory = true
        worksCountLabel.textColor = .secondaryLabel
        worksCountLabel.lineBreakMode = .byTruncatingTail

        statsStack.axis = .horizontal
        statsStack.alignment = .center
        statsStack.spacing = 6
        statsStack.translatesAutoresizingMaskIntoConstraints = false
        [idLabel, dot1Label, followingButton, dot2Label, worksCountLabel].forEach {
            statsStack.addArrangedSubview($0)
        }
        centeredColumn.addSubview(statsStack)

        bioDetailButton.translatesAutoresizingMaskIntoConstraints = false
        bioDetailButton.addTarget(self, action: #selector(tapDetail), for: .touchUpInside)
        centeredColumn.addSubview(bioDetailButton)

        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.addTarget(self, action: #selector(tapFollow), for: .touchUpInside)
        centeredColumn.addSubview(followButton)

        primaryControl.preferredControlHeight = 38
        primaryControl.horizontalItemPadding = isPad ? 14 : 11
        primaryControl.apportionsSegmentWidthsByContent = true
        primaryControl.translatesAutoresizingMaskIntoConstraints = false
        primaryControl.addTarget(self, action: #selector(changedPrimary), for: .valueChanged)
        centeredColumn.addSubview(primaryControl)

        let stretchWidth = centeredColumn.widthAnchor.constraint(equalTo: contentView.widthAnchor)
        stretchWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            centeredColumn.topAnchor.constraint(equalTo: contentView.topAnchor),
            centeredColumn.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            centeredColumn.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            centeredColumn.widthAnchor.constraint(lessThanOrEqualToConstant: 720),
            stretchWidth,

            bannerPlaceholder.topAnchor.constraint(equalTo: centeredColumn.topAnchor, constant: 8),
            bannerPlaceholder.leadingAnchor.constraint(equalTo: centeredColumn.leadingAnchor),
            bannerPlaceholder.trailingAnchor.constraint(equalTo: centeredColumn.trailingAnchor),
            bannerPlaceholder.heightAnchor.constraint(equalToConstant: isPad ? 172 : 154),

            bannerImageView.topAnchor.constraint(equalTo: bannerPlaceholder.topAnchor),
            bannerImageView.leadingAnchor.constraint(equalTo: bannerPlaceholder.leadingAnchor),
            bannerImageView.trailingAnchor.constraint(equalTo: bannerPlaceholder.trailingAnchor),
            bannerImageView.bottomAnchor.constraint(equalTo: bannerPlaceholder.bottomAnchor),

            avatarContainer.leadingAnchor.constraint(equalTo: centeredColumn.leadingAnchor, constant: 12),
            avatarContainer.centerYAnchor.constraint(equalTo: bannerPlaceholder.bottomAnchor),
            avatarContainer.widthAnchor.constraint(equalToConstant: 78),
            avatarContainer.heightAnchor.constraint(equalToConstant: 78),

            avatarImageView.centerXAnchor.constraint(equalTo: avatarContainer.centerXAnchor),
            avatarImageView.centerYAnchor.constraint(equalTo: avatarContainer.centerYAnchor),
            avatarImageView.widthAnchor.constraint(equalToConstant: 70),
            avatarImageView.heightAnchor.constraint(equalToConstant: 70),

            followButton.trailingAnchor.constraint(equalTo: centeredColumn.trailingAnchor, constant: -4),
            followButton.topAnchor.constraint(equalTo: bannerPlaceholder.bottomAnchor, constant: 10),

            nameLabel.topAnchor.constraint(equalTo: avatarContainer.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: centeredColumn.leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: centeredColumn.trailingAnchor, constant: -4),

            statsStack.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            statsStack.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            statsStack.trailingAnchor.constraint(lessThanOrEqualTo: nameLabel.trailingAnchor),
            statsStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),

            bioDetailButton.topAnchor.constraint(equalTo: statsStack.bottomAnchor, constant: 3),
            bioDetailButton.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            bioDetailButton.trailingAnchor.constraint(lessThanOrEqualTo: nameLabel.trailingAnchor),
            bioDetailButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 24),

            primaryControl.topAnchor.constraint(equalTo: bioDetailButton.bottomAnchor, constant: 12),
            primaryControl.centerXAnchor.constraint(equalTo: centeredColumn.centerXAnchor),
            primaryControl.widthAnchor.constraint(lessThanOrEqualTo: centeredColumn.widthAnchor),
            primaryControl.heightAnchor.constraint(equalToConstant: 38),
        ])
    }

    func setSelectedPrimaryTab(_ index: Int, animated: Bool) {
        primaryControl.setSelectedIndex(index, animated: animated)
        primaryControl.setNeedsLayout()
    }

    @objc private func tapFollow() {
        onToggleFollow?()
    }

    @objc private func tapFollowing() {
        onTapFollowing?()
    }

    @objc private func tapDetail() {
        onTapDetail?()
    }

    @objc private func changedPrimary() {
        onSelectPrimary?(primaryControl.selectedSegmentIndex)
    }
}

// MARK: - Profile Novel Cell

private final class ProfileNovelCell: UICollectionViewCell {
    static let reuseIdentifier = "ProfileNovelCell"
    static let preferredHeight: CGFloat = 138

    private let card = UIView()
    private let coverContainer = UIView()
    private let coverImageView = UIImageView()
    private let nsfwOverlay = NsfwStarMaskView()
    private let r18Badge = UILabel()
    private let contentStack = UIStackView()
    private let seriesPill = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let tagsStack = UIStackView()

    private var coverToken: UUID?
    private var generation = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorder()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        generation += 1
        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        coverImageView.image = nil
        coverImageView.isHidden = false
        coverImageView.alpha = 1
        nsfwOverlay.reset()
        seriesPill.isHidden = true
        r18Badge.isHidden = true
        for view in tagsStack.arrangedSubviews {
            tagsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func updateBorder() {
        let dark = traitCollection.userInterfaceStyle == .dark
        card.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.05)).cgColor
    }

    private func buildView() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        card.backgroundColor = .pixapCardBackground
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        updateBorder()

        coverContainer.backgroundColor = .tertiarySystemFill
        coverContainer.layer.cornerRadius = 10
        coverContainer.layer.cornerCurve = .continuous
        coverContainer.clipsToBounds = true
        coverContainer.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(coverContainer)

        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverImageView.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(coverImageView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(nsfwOverlay)

        r18Badge.text = " R-18 "
        r18Badge.font = .systemFont(ofSize: 9.5, weight: .bold)
        r18Badge.textColor = .white
        r18Badge.backgroundColor = UIColor.systemRed.withAlphaComponent(0.88)
        r18Badge.layer.cornerRadius = 6
        r18Badge.clipsToBounds = true
        r18Badge.isHidden = true
        r18Badge.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(r18Badge)

        seriesPill.font = .systemFont(ofSize: 11, weight: .semibold)
        seriesPill.textColor = .tintColor
        seriesPill.backgroundColor = UIColor.tintColor.withAlphaComponent(0.12)
        seriesPill.layer.cornerRadius = 7
        seriesPill.layer.cornerCurve = .continuous
        seriesPill.clipsToBounds = true
        seriesPill.lineBreakMode = .byTruncatingTail
        seriesPill.isHidden = true

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = .systemFont(ofSize: 12, weight: .medium)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 1

        tagsStack.axis = .horizontal
        tagsStack.alignment = .center
        tagsStack.spacing = 5
        tagsStack.distribution = .fill

        contentStack.axis = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 5
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(seriesPill)
        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(metaLabel)
        contentStack.addArrangedSubview(tagsStack)
        card.addSubview(contentStack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            coverContainer.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            coverContainer.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            coverContainer.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            coverContainer.widthAnchor.constraint(equalToConstant: 80),

            coverImageView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            nsfwOverlay.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            nsfwOverlay.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            nsfwOverlay.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            r18Badge.topAnchor.constraint(equalTo: coverContainer.topAnchor, constant: 5),
            r18Badge.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor, constant: 5),
            r18Badge.heightAnchor.constraint(equalToConstant: 16),

            contentStack.leadingAnchor.constraint(equalTo: coverContainer.trailingAnchor, constant: 12),
            contentStack.topAnchor.constraint(equalTo: coverContainer.topAnchor, constant: 1),
            contentStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            contentStack.bottomAnchor.constraint(lessThanOrEqualTo: coverContainer.bottomAnchor),

            seriesPill.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    func configure(with novel: PixivNovel, nsfwMode: String) {
        generation += 1
        let gen = generation
        let lang = PixAPRuntime.shared.settings.language

        if novel.series.hasValidSeries, let sTitle = novel.series.title, !sTitle.isEmpty {
            seriesPill.text = "  \(sTitle)  "
            seriesPill.isHidden = false
        } else {
            seriesPill.isHidden = true
        }

        titleLabel.text = novel.title
        r18Badge.isHidden = !novel.isR18

        let charsText: String = {
            if novel.textLength >= 10_000 {
                let formatted = String(format: "%.1f", Double(novel.textLength) / 10_000.0)
                return String(
                    format: PixAPL10n.text("novel_word_count_ten_thousand_format", language: lang, fallback: "%@万字"),
                    formatted
                )
            }
            return String(
                format: PixAPL10n.text("novel_word_count_format", language: lang, fallback: "%d 字"),
                novel.textLength
            )
        }()
        var metaParts: [String] = [charsText, "♥ \(novel.totalBookmarks)"]
        if novel.isAI {
            metaParts.append("AI")
        }
        metaLabel.text = metaParts.joined(separator: "  ·  ")

        for view in tagsStack.arrangedSubviews {
            tagsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for tag in novel.tags.prefix(3) {
            let pill = UILabel()
            pill.text = " #\(tag.translatedName ?? tag.name) "
            pill.font = .systemFont(ofSize: 11, weight: .medium)
            pill.textColor = .secondaryLabel
            pill.backgroundColor = .tertiarySystemFill
            pill.layer.cornerRadius = 8
            pill.layer.cornerCurve = .continuous
            pill.clipsToBounds = true
            pill.lineBreakMode = .byTruncatingTail
            pill.heightAnchor.constraint(equalToConstant: 20).isActive = true
            tagsStack.addArrangedSubview(pill)
        }
        tagsStack.isHidden = tagsStack.arrangedSubviews.isEmpty

        let effectiveMode = novel.isR18 ? nsfwMode : "show"
        let replaces = effectiveMode == "replace"
        let blurred = effectiveMode == "mask"
        coverImageView.isHidden = replaces
        nsfwOverlay.apply(mode: effectiveMode, seed: novel.id)

        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        guard !replaces else {
            coverImageView.image = nil
            return
        }
        let coverRaw = novel.imageUrls.medium.isEmpty ? novel.imageUrls.squareMedium : novel.imageUrls.medium
        let (path, url) = NativeCoreService.shared.resolveLocalOrRemote(coverRaw)
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: path, url: url, blurred: blurred) {
            coverImageView.setArtworkImage(cached, animated: false)
        } else {
            coverImageView.image = nil
            coverImageView.alpha = 0
            coverToken = NativeArtworkImageLoader.shared.loadImage(
                path: path,
                url: url,
                blurred: blurred
            ) { [weak self] img in
                guard let self, self.generation == gen, let img else { return }
                self.coverImageView.setArtworkImage(img, animated: true)
            }
        }
    }
}

// MARK: - Profile Detail Modal Sheet

/// Native Liquid Glass modal sheet displaying full artist details (identity, stats,
/// translated bio with original/translated toggle, and external links).
private final class ProfileDetailSheetViewController: UIViewController {
    private struct BioLinkItem {
        let symbol: String
        let title: String
        let url: String
    }

    private var profile: UserProfileSnapshot
    private var translatedBio: String?
    private var showingOriginal: Bool
    private let onToggleTranslation: () -> Void
    private let onTapFollowing: () -> Void
    private let onOpenURL: (String, UIViewController) -> Void

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()

    // Identity card
    private let identityCard = UIView()
    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let metaLabel = UILabel()
    private let copyIdButton = UIButton(type: .system)
    private var avatarToken: UUID?

    // Stats card
    private let statsCard = UIView()
    private let statsStack = UIStackView()

    // Bio card
    private let bioCard = UIView()
    private let bioTitleLabel = UILabel()
    private let translateToggleButton = TranslationRevealAnimator.makeToggleButton(
        accessibilityLabel: PixAPL10n.text("profile_toggle_bio_translation", language: PixAPRuntime.shared.settings.language, fallback: "切换简介原文与译文")
    )
    private let bioLabel = UILabel()

    // Links card
    private let linksCard = UIView()
    private let linksTitleLabel = UILabel()
    private let linksStack = UIStackView()

    init(
        profile: UserProfileSnapshot,
        translatedBio: String?,
        showingOriginal: Bool,
        onToggleTranslation: @escaping () -> Void,
        onTapFollowing: @escaping () -> Void,
        onOpenURL: @escaping (String, UIViewController) -> Void
    ) {
        self.profile = profile
        self.translatedBio = translatedBio
        self.showingOriginal = showingOriginal
        self.onToggleTranslation = onToggleTranslation
        self.onTapFollowing = onTapFollowing
        self.onOpenURL = onOpenURL
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NativeArtworkImageLoader.shared.cancel(avatarToken)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        let lang = PixAPRuntime.shared.settings.language
        title = PixAPL10n.text("profile_detail_title", language: lang, fallback: "画师详情")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleClose)
        )

        buildLayout()
        render(animated: false)
    }

    func updateProfile(
        _ profile: UserProfileSnapshot,
        translatedBio: String?,
        showingOriginal: Bool,
        animated: Bool
    ) {
        self.profile = profile
        self.translatedBio = translatedBio
        self.showingOriginal = showingOriginal
        guard isViewLoaded else { return }
        render(animated: animated)
    }

    private func buildLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        // 1. Identity Card
        styleCard(identityCard)
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = 26
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 18, weight: .bold)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 2

        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 0

        let nameStack = UIStackView(arrangedSubviews: [nameLabel, metaLabel])
        nameStack.axis = .vertical
        nameStack.spacing = 3
        nameStack.translatesAutoresizingMaskIntoConstraints = false

        copyIdButton.translatesAutoresizingMaskIntoConstraints = false
        copyIdButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        copyIdButton.setContentHuggingPriority(.required, for: .horizontal)
        copyIdButton.addTarget(self, action: #selector(handleCopyID), for: .touchUpInside)

        identityCard.addSubview(avatarView)
        identityCard.addSubview(nameStack)
        identityCard.addSubview(copyIdButton)

        NSLayoutConstraint.activate([
            avatarView.leadingAnchor.constraint(equalTo: identityCard.leadingAnchor, constant: 16),
            avatarView.topAnchor.constraint(equalTo: identityCard.topAnchor, constant: 16),
            avatarView.bottomAnchor.constraint(lessThanOrEqualTo: identityCard.bottomAnchor, constant: -16),
            avatarView.widthAnchor.constraint(equalToConstant: 52),
            avatarView.heightAnchor.constraint(equalToConstant: 52),

            nameStack.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            nameStack.topAnchor.constraint(equalTo: identityCard.topAnchor, constant: 16),
            nameStack.bottomAnchor.constraint(lessThanOrEqualTo: identityCard.bottomAnchor, constant: -16),
            nameStack.trailingAnchor.constraint(lessThanOrEqualTo: copyIdButton.leadingAnchor, constant: -10),

            copyIdButton.trailingAnchor.constraint(equalTo: identityCard.trailingAnchor, constant: -14),
            copyIdButton.centerYAnchor.constraint(equalTo: identityCard.centerYAnchor),
        ])

        // 2. Stats Card
        styleCard(statsCard)
        statsStack.axis = .horizontal
        statsStack.distribution = .fillEqually
        statsStack.alignment = .center
        statsStack.translatesAutoresizingMaskIntoConstraints = false
        statsCard.addSubview(statsStack)
        NSLayoutConstraint.activate([
            statsStack.topAnchor.constraint(equalTo: statsCard.topAnchor, constant: 12),
            statsStack.bottomAnchor.constraint(equalTo: statsCard.bottomAnchor, constant: -12),
            statsStack.leadingAnchor.constraint(equalTo: statsCard.leadingAnchor, constant: 8),
            statsStack.trailingAnchor.constraint(equalTo: statsCard.trailingAnchor, constant: -8),
        ])

        // 3. Bio Card
        styleCard(bioCard)
        bioTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        bioTitleLabel.textColor = .secondaryLabel
        bioTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        translateToggleButton.isHidden = true
        translateToggleButton.addTarget(self, action: #selector(handleToggleTranslation), for: .touchUpInside)

        bioLabel.font = .preferredFont(forTextStyle: .body)
        bioLabel.textColor = .label
        bioLabel.numberOfLines = 0
        bioLabel.translatesAutoresizingMaskIntoConstraints = false

        bioCard.addSubview(bioTitleLabel)
        bioCard.addSubview(translateToggleButton)
        bioCard.addSubview(bioLabel)

        NSLayoutConstraint.activate([
            bioTitleLabel.topAnchor.constraint(equalTo: bioCard.topAnchor, constant: 14),
            bioTitleLabel.leadingAnchor.constraint(equalTo: bioCard.leadingAnchor, constant: 16),

            translateToggleButton.centerYAnchor.constraint(equalTo: bioTitleLabel.centerYAnchor),
            translateToggleButton.trailingAnchor.constraint(equalTo: bioCard.trailingAnchor, constant: -12),
            translateToggleButton.widthAnchor.constraint(equalToConstant: 30),
            translateToggleButton.heightAnchor.constraint(equalToConstant: 30),

            bioLabel.topAnchor.constraint(equalTo: bioTitleLabel.bottomAnchor, constant: 10),
            bioLabel.leadingAnchor.constraint(equalTo: bioCard.leadingAnchor, constant: 16),
            bioLabel.trailingAnchor.constraint(equalTo: bioCard.trailingAnchor, constant: -16),
            bioLabel.bottomAnchor.constraint(equalTo: bioCard.bottomAnchor, constant: -16),
        ])

        // 4. Links Card
        styleCard(linksCard)
        linksTitleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        linksTitleLabel.textColor = .secondaryLabel
        linksTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        linksStack.axis = .vertical
        linksStack.alignment = .leading
        linksStack.spacing = 8
        linksStack.translatesAutoresizingMaskIntoConstraints = false

        linksCard.addSubview(linksTitleLabel)
        linksCard.addSubview(linksStack)

        NSLayoutConstraint.activate([
            linksTitleLabel.topAnchor.constraint(equalTo: linksCard.topAnchor, constant: 14),
            linksTitleLabel.leadingAnchor.constraint(equalTo: linksCard.leadingAnchor, constant: 16),
            linksTitleLabel.trailingAnchor.constraint(equalTo: linksCard.trailingAnchor, constant: -16),

            linksStack.topAnchor.constraint(equalTo: linksTitleLabel.bottomAnchor, constant: 10),
            linksStack.leadingAnchor.constraint(equalTo: linksCard.leadingAnchor, constant: 16),
            linksStack.trailingAnchor.constraint(lessThanOrEqualTo: linksCard.trailingAnchor, constant: -16),
            linksStack.bottomAnchor.constraint(equalTo: linksCard.bottomAnchor, constant: -16),
        ])

        [identityCard, statsCard, bioCard, linksCard].forEach { contentStack.addArrangedSubview($0) }

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 12),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
        ])
    }

    private func styleCard(_ card: UIView) {
        card.backgroundColor = .pixapCardBackground
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
    }

    private func render(animated: Bool) {
        let lang = PixAPRuntime.shared.settings.language
        nameLabel.text = profile.name

        var metaParts: [String] = ["ID \(profile.id)"]
        if !profile.account.isEmpty {
            metaParts.append("@\(profile.account)")
        }
        if let region = profile.region?.trimmingCharacters(in: .whitespacesAndNewlines), !region.isEmpty {
            metaParts.append(region)
        }
        metaLabel.text = metaParts.joined(separator: " · ")

        var copyCfg = UIButton.Configuration.glass()
        copyCfg.cornerStyle = .capsule
        copyCfg.image = UIImage(
            systemName: "doc.on.doc",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        copyCfg.title = "ID"
        copyCfg.imagePadding = 4
        copyCfg.baseForegroundColor = .secondaryLabel
        copyCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        copyCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12, weight: .semibold)
            return out
        }
        copyIdButton.configuration = copyCfg
        copyIdButton.applyLiquidGlassButtonStyle()

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        let avatarUrl = profile.avatarUrl.isEmpty ? nil : profile.avatarUrl
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: profile.avatarPath, url: avatarUrl) {
            avatarView.setArtworkImage(cached, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(path: profile.avatarPath, url: avatarUrl, priority: true) { [weak self] img in
                guard let self, let img else { return }
                self.avatarView.setArtworkImage(img, animated: true)
            }
        }

        // Stats row
        statsStack.arrangedSubviews.forEach {
            statsStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let statItems: [(String, Int, Bool)] = [
            (PixAPL10n.text("illust", language: lang, fallback: "插画"), profile.totalIllusts, false),
            (PixAPL10n.text("manga", language: lang, fallback: "漫画"), profile.totalManga, false),
            (PixAPL10n.text("novel", language: lang, fallback: "小说"), profile.totalNovels, false),
            (PixAPL10n.text("quick_view_following", language: lang, fallback: "关注"), profile.totalFollowUsers, true),
        ]
        for (label, count, isFollowing) in statItems {
            let col = UIStackView()
            col.axis = .vertical
            col.alignment = .center
            col.spacing = 2
            let valLabel = UILabel()
            valLabel.text = "\(count)"
            valLabel.font = .monospacedDigitSystemFont(ofSize: 17, weight: .bold)
            valLabel.textColor = isFollowing ? .tintColor : .label
            let capLabel = UILabel()
            capLabel.text = isFollowing ? "\(label) ›" : label
            capLabel.font = .preferredFont(forTextStyle: .caption1)
            capLabel.textColor = isFollowing ? .tintColor : .secondaryLabel
            col.addArrangedSubview(valLabel)
            col.addArrangedSubview(capLabel)
            if isFollowing {
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTapFollowing))
                col.isUserInteractionEnabled = true
                col.addGestureRecognizer(tap)
            }
            statsStack.addArrangedSubview(col)
        }

        // Bio
        bioTitleLabel.text = PixAPL10n.text("profile_detail_bio_section", language: lang, fallback: "个人简介")
        let emptyBio = PixAPL10n.text("profile_empty_bio", language: lang, fallback: "暂无个人简介")
        let rawBio = profile.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalText = rawBio.isEmpty ? emptyBio : rawBio
        let hasTranslation = !rawBio.isEmpty
            && TranslationService.shared.isFeatureAvailable
            && (translatedBio?.isEmpty == false)
            && translatedBio != rawBio
        translateToggleButton.isHidden = !hasTranslation
        TranslationRevealAnimator.updateToggleButton(translateToggleButton, showingOriginal: showingOriginal)
        let displayBio = (hasTranslation && !showingOriginal) ? (translatedBio ?? originalText) : originalText
        TranslationRevealAnimator.applyMagicSweep(to: bioLabel, newText: displayBio, animated: animated)

        // Links
        linksTitleLabel.text = PixAPL10n.text("profile_detail_links_section", language: lang, fallback: "相关链接")
        linksStack.arrangedSubviews.forEach {
            linksStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let items = Self.linkItems(for: profile)
        linksCard.isHidden = items.isEmpty
        for item in items {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.glass()
            cfg.cornerStyle = .capsule
            cfg.image = UIImage(
                systemName: item.symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            )
            cfg.title = item.title
            cfg.titleLineBreakMode = .byTruncatingTail
            cfg.imagePadding = 6
            cfg.baseForegroundColor = .tintColor
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 13, bottom: 7, trailing: 13)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 13.5, weight: .medium)
                return out
            }
            btn.configuration = cfg
            btn.applyLiquidGlassButtonStyle()
            btn.heightAnchor.constraint(equalToConstant: 36).isActive = true
            let targetURL = item.url
            btn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.onOpenURL(targetURL, self)
            }, for: .touchUpInside)
            linksStack.addArrangedSubview(btn)
        }
    }

    private static func linkItems(for profile: UserProfileSnapshot) -> [BioLinkItem] {
        var result: [BioLinkItem] = []
        if let web = profile.webpage?.trimmingCharacters(in: .whitespacesAndNewlines), !web.isEmpty {
            let display = web
                .replacingOccurrences(of: "https://", with: "")
                .replacingOccurrences(of: "http://", with: "")
                .replacingOccurrences(of: "www.", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            result.append(BioLinkItem(symbol: "globe", title: display.isEmpty ? web : display, url: web))
        }
        if let tw = profile.twitterUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !tw.isEmpty {
            let display = tw
                .replacingOccurrences(of: "https://twitter.com/", with: "@")
                .replacingOccurrences(of: "https://x.com/", with: "@")
                .replacingOccurrences(of: "http://twitter.com/", with: "@")
                .replacingOccurrences(of: "https://", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            result.append(BioLinkItem(symbol: "at", title: display.isEmpty ? tw : display, url: tw))
        }
        return result
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleCopyID() {
        UIPasteboard.general.string = "\(profile.id)"
        PixAPHaptics.notification(.success)
        let lang = PixAPRuntime.shared.settings.language
        NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
    }

    @objc private func handleTapFollowing() {
        onTapFollowing()
    }

    @objc private func handleToggleTranslation() {
        onToggleTranslation()
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

// MARK: - Native User Following List ViewController

final class UserFollowingListViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UICollectionViewDelegateFlowLayout,
    ArtworkZoomSourceProviding
{
    private let userId: Int
    private let userName: String
    private let isMe: Bool

    private var restrictIndex = 0 // 0: public, 1: private
    private var users: [UserPreviewItem] = []
    private var nextUrl: String?
    private var isLoading = false
    private var fetchGeneration = 0
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var activeArtistZoomID: Int?
    private weak var activePager: ArtworkPagerViewController?
    private var lastSafeAreaInsets: UIEdgeInsets = .zero
    private var lastBoundsWidth: CGFloat = 0

    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let titleGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let titleLabel = UILabel()
    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let restrictControl = LiquidGlassSegmentedControl()

    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()

    private var isPad: Bool {
        UIDevice.current.isPadOrMac && view.bounds.width >= 600
    }

    init(userId: Int, userName: String, isMe: Bool) {
        self.userId = userId
        self.userName = userName
        self.isMe = isMe
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(userId:userName:isMe:)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground

        buildCollectionView()
        buildStatusViews()
        buildTopBar()
        navigationController?.enableSystemEdgeSwipeBack()
        applyLayoutMetrics()
        fetch(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLayoutMetrics()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyLayoutMetrics()
    }

    private func buildCollectionView() {
        flowLayout.scrollDirection = .vertical
        flowLayout.minimumLineSpacing = 12
        flowLayout.minimumInteritemSpacing = 12

        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            NativeArtistPreviewCell.self,
            forCellWithReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier
        )
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildStatusViews() {
        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: safe.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 60),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func buildTopBar() {
        let lang = PixAPRuntime.shared.settings.language
        topBar.backgroundColor = .clear
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        var backCfg = UIButton.Configuration.glass()
        backCfg.cornerStyle = .capsule
        backCfg.image = UIImage(
            systemName: "chevron.backward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        backCfg.baseForegroundColor = .label
        backCfg.contentInsets = .zero
        backButton.configuration = backCfg
        backButton.applyLiquidGlassButtonStyle()
        backButton.accessibilityLabel = PixAPL10n.text("back", language: lang, fallback: "返回")
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        topBar.addSubview(backButton)

        titleGlass.cornerConfiguration = .capsule()
        titleGlass.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = String(
            format: PixAPL10n.text("profile_following_list_title_format", language: lang, fallback: "%@ 的关注"),
            userName
        )
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleGlass.contentView.addSubview(titleLabel)
        topBar.addSubview(titleGlass)

        let safe = view.safeAreaLayoutGuide
        let titleCenterX = titleGlass.centerXAnchor.constraint(equalTo: topBar.centerXAnchor)
        titleCenterX.priority = .defaultLow

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            titleCenterX,
            titleGlass.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            titleGlass.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 10),
            titleGlass.trailingAnchor.constraint(lessThanOrEqualTo: topBar.trailingAnchor, constant: -10),
            titleGlass.heightAnchor.constraint(equalToConstant: 38),

            titleLabel.leadingAnchor.constraint(equalTo: titleGlass.contentView.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: titleGlass.contentView.trailingAnchor, constant: -16),
            titleLabel.centerYAnchor.constraint(equalTo: titleGlass.contentView.centerYAnchor),
        ])

        if isMe {
            restrictControl.configure(
                titles: [
                    PixAPL10n.text("public", language: lang, fallback: "公开"),
                    PixAPL10n.text("private", language: lang, fallback: "私密"),
                ],
                selectedIndex: 0
            )
            restrictControl.preferredControlHeight = 36
            restrictControl.apportionsSegmentWidthsByContent = true
            restrictControl.translatesAutoresizingMaskIntoConstraints = false
            restrictControl.addTarget(self, action: #selector(handleRestrictChanged), for: .valueChanged)
            view.addSubview(restrictControl)

            NSLayoutConstraint.activate([
                restrictControl.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
                restrictControl.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                restrictControl.heightAnchor.constraint(equalToConstant: 36),
            ])
        }
    }

    private func applyLayoutMetrics() {
        let side: CGFloat = isPad ? 16 : 12
        let safe = view.safeAreaInsets
        let adjusted = collectionView.adjustedContentInset
        let targetInset = UIEdgeInsets(
            top: 10,
            left: side + max(0, safe.left - adjusted.left),
            bottom: 24,
            right: side + max(0, safe.right - adjusted.right)
        )
        let geometryChanged = lastSafeAreaInsets != safe || abs(lastBoundsWidth - view.bounds.width) > 0.5
        if flowLayout.sectionInset != targetInset || geometryChanged {
            flowLayout.sectionInset = targetInset
            flowLayout.invalidateLayout()
        }
        lastSafeAreaInsets = safe
        lastBoundsWidth = view.bounds.width
        let topInset: CGFloat = isMe ? 102 : 58
        if abs(collectionView.contentInset.top - topInset) > 0.5 {
            collectionView.contentInset.top = topInset
            collectionView.verticalScrollIndicatorInsets.top = topInset
        }
    }

    @objc private func handleBack() {
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleRefresh() {
        fetch(reset: true)
    }

    @objc private func handleRestrictChanged() {
        let next = restrictControl.selectedSegmentIndex
        guard next != restrictIndex else { return }
        PixAPHaptics.selection()
        restrictIndex = next
        users = []
        nextUrl = nil
        collectionView.reloadData()
        fetch(reset: true)
    }

    private func fetch(reset: Bool) {
        if reset {
            fetchGeneration += 1
            isLoading = true
            errorStateView.hide()
            emptyLabel.isHidden = true
            if users.isEmpty {
                loadingIndicator.startAnimating()
            }
        } else {
            guard !isLoading, let cursor = nextUrl, !cursor.isEmpty else { return }
            isLoading = true
        }
        let gen = fetchGeneration
        let uid = userId
        let restrict = (isMe && restrictIndex == 1) ? "private" : "public"
        let cursor = reset ? nil : nextUrl
        Task { @MainActor [weak self] in
            guard let self else { return }
            let snap = await NativeCoreService.shared.fetchUserFollowingPage(
                userId: uid,
                restrict: restrict,
                nextUrl: cursor
            )
            guard self.fetchGeneration == gen else { return }
            self.isLoading = false
            self.loadingIndicator.stopAnimating()
            self.refreshControl.endRefreshing()
            if let err = snap.error {
                if self.users.isEmpty {
                    self.emptyLabel.isHidden = true
                    self.errorStateView.show(message: err) { [weak self] in
                        self?.fetch(reset: true)
                    }
                } else {
                    NativeHUD.showError(err)
                }
                return
            }
            self.errorStateView.hide()
            self.config = snap.config
            self.nextUrl = snap.nextUrl
            if reset {
                self.users = snap.users
            } else {
                let seen = Set(self.users.map(\.id))
                self.users.append(contentsOf: snap.users.filter { !seen.contains($0.id) })
            }
            let lang = PixAPRuntime.shared.settings.language
            self.emptyLabel.text = PixAPL10n.text("quick_view_empty_following", language: lang, fallback: "暂无关注的画师")
            self.emptyLabel.isHidden = !self.users.isEmpty
            self.collectionView.reloadData()
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        users.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier,
            for: indexPath
        ) as! NativeArtistPreviewCell
        guard users.indices.contains(indexPath.item) else { return cell }
        let artist = users[indexPath.item]
        cell.configure(with: artist, nsfwMode: config.effectiveNsfwMode)
        cell.onTapArtist = { [weak self] in
            self?.openArtistProfile(artist)
        }
        cell.onToggleFollow = { [weak self] in
            self?.toggleFollowArtist(userId: artist.id, forcePrivate: false)
        }
        cell.onTogglePrivateFollow = { [weak self] _ in
            self?.toggleFollowArtist(userId: artist.id, forcePrivate: true)
        }
        cell.onTapArtwork = { [weak self] artIndex, _ in
            self?.openArtistPreviewPager(artist: artist, initialIndex: artIndex)
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if !isLoading, !users.isEmpty, indexPath.item >= max(users.count - 4, 0) {
            fetch(reset: false)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        if remaining < 600 { fetch(reset: false) }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let side: CGFloat = isPad ? 16 : 12
        let spacing: CGFloat = 12
        let adjusted = collectionView.adjustedContentInset
        let secInset = flowLayout.sectionInset
        let rawWidth = max(
            160,
            collectionView.bounds.width
                - adjusted.left
                - adjusted.right
                - secInset.left
                - secInset.right
        )
        let cols = CGFloat(max(1, Int(ceil(rawWidth / 600.0))))
        let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
        let height = NativeArtistPreviewCell.preferredHeight(forWidth: cardWidth)
        return CGSize(width: cardWidth, height: height)
    }

    // MARK: - Actions & Zoom

    private func openArtistProfile(_ artist: UserPreviewItem) {
        let vc = UserProfileViewController(
            userId: artist.id,
            initialName: artist.name,
            initialAvatarPath: artist.avatarPath,
            initialAvatarUrl: artist.avatarUrl,
            initialFollowed: artist.isFollowed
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

    private func toggleFollowArtist(userId: Int, forcePrivate: Bool) {
        guard let index = users.firstIndex(where: { $0.id == userId }) else { return }
        PixAPHaptics.selection()
        let previousFollowed = users[index].isFollowed
        let next = forcePrivate ? true : !previousFollowed
        users[index].isFollowed = next
        collectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await NativeCoreService.shared.followAuthorWithResult(
                id: userId,
                follow: next,
                isPrivate: forcePrivate
            )
            if !ok {
                if let idx = self.users.firstIndex(where: { $0.id == userId }) {
                    self.users[idx].isFollowed = previousFollowed
                    self.collectionView.reloadItems(at: [IndexPath(item: idx, section: 0)])
                }
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
        }
    }

    private func openArtistPreviewPager(artist: UserPreviewItem, initialIndex: Int) {
        guard !artist.illusts.isEmpty else { return }
        activeArtistZoomID = artist.id
        let pager = ArtworkPagerViewController(
            items: artist.illusts,
            initialIndex: min(max(0, initialIndex), artist.illusts.count - 1),
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let artistID = activeArtistZoomID,
              let idx = users.firstIndex(where: { $0.id == artistID }),
              let cell = collectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? NativeArtistPreviewCell else {
            return nil
        }
        return cell.transitionImageView(forArtworkID: id)
    }

    func requestMoreArtworksForPager() {}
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
