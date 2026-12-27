import PixAPCore
import SwiftUI
import UIKit

/// 3.0 Dynamic Feed root controller (Structure 1: `插画·漫画 | 小说 | 追更`).
///
/// Confirmed UX architecture:
/// - Top `ProgressiveBlurTopTabBar` (`插画·漫画 | 小说 | 追更`), centered on iPhone & iPad.
/// - Natural-scrolling `FeedArtistAvatarStripView` (no green dots, newest-first per media,
///   flood-fallback cached via `FeedArtistCacheStore`, 15 iPhone / 25 iPad cap, borderless `全部关注`).
/// - Floating single-layer `LiquidGlassSegmentedControl` (`全部 | 公开 | 私密 | 好友`, with MyPixiv merged
///   into `好友`): pins below the top bar after the avatar strip scrolls away, hides on scroll-up
///   (scrolling down content), reappears immediately on scroll-down or at top; centered on iPhone,
///   left-aligned on iPad.
/// - `追更`: cardless Infuse-style horizontal detail shelves for followed Manga & Novel series.
// 用户决策：3.0 动态页严格采用结构 1（插画·漫画 / 小说 / 追更）；下滑头像自然消失、筛选器触顶后上滑隐藏下滑即现（iPhone 居中 / iPad 靠左）；好 P 友融入「好友」档、全应用「非公开」更名为「私密」。
final class UnifiedFeedViewController: UIViewController {
    enum PrimaryTab: Int, CaseIterable {
        case illustManga = 0
        case novel = 1
        case watchlist = 2
        case subscriptions = 3
    }

    enum RestrictFilter: Int, CaseIterable {
        case all = 0
        case publicOnly = 1
        case privateOnly = 2
        case friends = 3

        var apiRestrict: String {
            switch self {
            case .all: return "all"
            case .publicOnly: return "public"
            case .privateOnly: return "private"
            case .friends: return "mypixiv"
            }
        }
    }

    enum WatchlistFilter: Int, CaseIterable {
        case all = 0
        case manga = 1
        case novel = 2
    }

    enum IllustSection: Int, CaseIterable {
        case avatarStrip
        case artworks
    }

    enum WatchlistRow: Equatable {
        case manga(PixivWatchlistMangaSeries, episodes: [ArtworkCardItem], loading: Bool)
        case novel(PixivNovelWatchlistItem, episodes: [InfuseNovelShelfCard], loading: Bool)

        var key: String {
            switch self {
            case .manga(let s, _, _): return "m_\(s.id)"
            case .novel(let s, _, _): return "n_\(s.id)"
            }
        }
    }

    @MainActor
    final class NovelFeedModel: ObservableObject {
        @Published var novels: [PixivNovel] = []
        @Published var isLoading = false
        @Published var errorMessage: String?
        @Published var hasMore = false
        @Published var revision: Int = 0
        @Published var topInset: CGFloat = 0
        @Published var bottomInset: CGFloat = 0
        @Published var horizontalLeadingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var horizontalTrailingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var gridSpacing: CGFloat = PixAPLayoutTokens.gridSpacingPhone
        @Published var isWideLayout: Bool = false
        @Published var scrollToTopToken: Int = 0
        let viewportTracker = VerticalViewportVisibilityTracker()
    }

    private let topTabBar = ProgressiveBlurTopTabBar()
    // 用户决策：全项目悬浮分段切换器统一采用单层真液态玻璃 LiquidGlassSegmentedControl。
    private let filterBarContainer = PassthroughContainerView()
    private let filterControl = LiquidGlassSegmentedControl()
    private var filterBarTopConstraint: NSLayoutConstraint?
    private var filterCenterXConstraint: NSLayoutConstraint?
    private var filterLeadingConstraint: NSLayoutConstraint?
    private var filterBarHiddenByScroll = false
    private var lastScrollOffsetY: CGFloat = 0

    // Illust·Manga + Watchlist collection view
    let illustAvatarStrip = FeedArtistAvatarStripView()
    let waterfallLayout = WaterfallLayout()
    lazy var illustCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    let illustRefreshControl = UIRefreshControl()
    private var directDownloadHandler: ArtworkCardDirectDownloadLongPressHandler?

    // Novel full-frame SwiftUI ScrollView + LazyVStack host (eliminates VStack infinite pagination & collapse)
    let novelAvatarStrip = FeedArtistAvatarStripView()
    let novelModel = NovelFeedModel()
    var novelHostController: UIHostingController<UnifiedNovelFeedListView>?
    var lastNovelScrollOffsetPastTop: CGFloat = 0

    // Watchlist Infuse shelves collection view
    private let watchlistLayout = UICollectionViewFlowLayout()
    lazy var watchlistCollectionView = UICollectionView(frame: .zero, collectionViewLayout: watchlistLayout)
    let watchlistRefreshControl = UIRefreshControl()

    // Subscriptions (4th tab: custom dual-mode feed)
    private lazy var subscriptionFeedController = SubscriptionDynamicFeedController()

    let loadingIndicator = TopDropLoadingIndicatorView()
    let emptyLabel = UILabel()
    let errorStateView = NativeErrorStateView()
    private let guestContainer = UIStackView()
    private let guestTitleLabel = UILabel()
    private let guestSubtitleLabel = UILabel()
    private let guestLoginButton = UIButton(type: .system)

    var selectedTab: PrimaryTab = .illustManga
    var illustFilter: RestrictFilter = .all
    var novelFilter: RestrictFilter = .all
    var watchlistFilter: WatchlistFilter = .all
    var selectedIllustArtist: CachedFeedArtist?
    var selectedNovelArtist: CachedFeedArtist?
    var illustArtists: [CachedFeedArtist] = []
    var novelArtists: [CachedFeedArtist] = []
    var illustArtistsByFilter: [RestrictFilter: [CachedFeedArtist]] = [:]
    var novelArtistsByFilter: [RestrictFilter: [CachedFeedArtist]] = [:]

    enum WatchlistEpisodeLoadState {
        case idle
        case loading
        case loaded
        case failed
    }

    var artworks: [ArtworkCardItem] = []
    var artworkNextURL: String?
    var novelNextURL: String?
    var watchlistRows: [WatchlistRow] = []
    var displayedWatchlistRows: [WatchlistRow] {
        switch watchlistFilter {
        case .all: return watchlistRows
        case .manga: return watchlistRows.filter { if case .manga = $0 { return true }; return false }
        case .novel: return watchlistRows.filter { if case .novel = $0 { return true }; return false }
        }
    }
    var watchlistMangaSeries: [PixivWatchlistMangaSeries] = []
    var watchlistNovelSeries: [PixivNovelWatchlistItem] = []
    var watchlistMangaNextURL: String?
    var watchlistNovelNextURL: String?
    var isLoadingMoreWatchlist = false
    var watchlistEpisodeStates: [String: WatchlistEpisodeLoadState] = [:]
    var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    var isLoggedIn = true
    var isFetchingIllust = false
    var illustAutoBackfillCount = 0
    var isFetchingNovel = false
    var isFetchingWatchlist = false
    var illustFetchGen = 0
    var novelFetchGen = 0
    var watchlistFetchGen = 0
    var illustFetchTask: Task<Void, Never>?
    var novelFetchTask: Task<Void, Never>?
    var watchlistFetchTask: Task<Void, Never>?
    private let illustAIFilterTasks = SmartWorkAIFilterTaskBag()
    private let novelAIFilterTasks = SmartWorkAIFilterTaskBag()
    var bookmarkSync = FeedBookmarkSyncTracker()
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?
    private var lastSyncedBoundsSize: CGSize = .zero
    var pendingRefetch = false
    weak var activeIllustPager: ArtworkPagerViewController?
    weak var activeWatchlistPager: ArtworkPagerViewController?

    var onRequestLogin: (() -> Void)?
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            additionalSafeAreaInsets.left = railInset
            if isViewLoaded { applyInsets() }
        }
    }

    init() {
        super.init(nibName: nil, bundle: nil)
        if case let .feed(section) = PixAPRuntime.shared.settings.welcomeLaunchDestination {
            switch section {
            case .illustManga:
                selectedTab = .illustManga
            case .novel:
                selectedTab = .novel
            case .watchlist:
                selectedTab = .watchlist
            case .friends:
                selectedTab = .illustManga
                illustFilter = .friends
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit {
        illustFetchTask?.cancel()
        novelFetchTask?.cancel()
        watchlistFetchTask?.cancel()
        illustAIFilterTasks.cancelAll()
        novelAIFilterTasks.cancelAll()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        additionalSafeAreaInsets.left = railInset
        config = liveDisplayConfig()

        buildIllustCollectionView()
        buildNovelView()
        buildWatchlistCollectionView()
        buildSubscriptionsView()
        buildStatusAndGuestViews()
        buildTopAndFilterBars()

        refreshLocalizedChrome()
        hydrateCachedAvatarStrips()
        restoreIllustDiskSnapshotIfAvailable()
        updateVisibleCanvas()
        applyInsets()

        subTabSwipeCoordinator = SubTabHorizontalSwipeCoordinator(
            hostView: view,
            canStep: { [weak self] delta in
                guard let self else { return false }
                let targetRaw = self.selectedTab.rawValue + delta
                return self.availableTabs.contains(where: { $0.rawValue == targetRaw })
            },
            onStep: { [weak self] delta in
                guard let self, let next = PrimaryTab(rawValue: self.selectedTab.rawValue + delta) else { return }
                self.topTabBar.setSelectedIndex(next.rawValue, animated: true)
                self.switchTab(to: next)
            },
            contentViewProvider: { [weak self] in self?.activeCanvasView() },
            companionViewsProvider: { [weak self] in
                guard let self, !self.filterBarContainer.isHidden else { return [] }
                return [self.filterBarContainer]
            },
            snapshotClipMinYProvider: { [weak self] in
                guard let self else { return 0 }
                return self.topTabBar.frame.maxY
            },
            onLiveDragChanged: { [weak self] _, progress in
                self?.topTabBar.setInteractiveSwipeProgress(progress)
            },
            onLiveDragEnded: { [weak self] committedDelta in
                guard let self else { return }
                if let delta = committedDelta, let next = PrimaryTab(rawValue: self.selectedTab.rawValue + delta) {
                    self.topTabBar.endInteractiveSwipe(commitToIndex: next.rawValue, animated: true)
                } else {
                    self.topTabBar.endInteractiveSwipe(commitToIndex: nil, animated: true)
                }
            }
        )

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationCacheDidClear, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleBookmarkDidChange(_:)))
        nc.addObserver(self, selector: #selector(handleNovelBookmarkDidChange(_:)), name: .pixapNovelBookmarkDidChange, object: nil)

        refreshActiveTab(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if pendingRefetch {
            pendingRefetch = false
            refreshActiveTab(reset: true)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artworkPrefetcher?.cancelAll()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        if size.width > 1, size.height > 1, size != lastSyncedBoundsSize {
            lastSyncedBoundsSize = size
            let live = liveDisplayConfig()
            if live.columns != waterfallLayout.defaultColumns || live.columns != config.columns {
                config = live
                waterfallLayout.defaultColumns = max(1, live.columns)
                waterfallLayout.invalidateLayout()
            }
            watchlistLayout.invalidateLayout()
        }
        applyInsets()
        updateFilterBarPosition(scrollView: activeScrollView(), animated: false)
    }

    // MARK: - Shell Forwarding API

    func scrollToTop() {
        guard isViewLoaded else { return }
        if selectedTab == .subscriptions {
            subscriptionFeedController.scrollToTop()
            return
        }
        if selectedTab == .novel {
            novelModel.scrollToTopToken &+= 1
            setFilterBarHidden(false, animated: true)
            return
        }
        guard let sv = activeScrollView() else { return }
        let insets = sv.adjustedContentInset
        sv.setContentOffset(CGPoint(x: -insets.left, y: -insets.top), animated: true)
        setFilterBarHidden(false, animated: true)
    }

    func refreshForAccountChange() {
        guard isViewLoaded else { return }
        selectedIllustArtist = nil
        selectedNovelArtist = nil
        artworks = []
        novelModel.novels = []
        watchlistRows = []
        watchlistMangaSeries = []
        watchlistNovelSeries = []
        watchlistMangaNextURL = nil
        watchlistNovelNextURL = nil
        watchlistEpisodeStates.removeAll()
        hydrateCachedAvatarStrips()
        restoreIllustDiskSnapshotIfAvailable()
        refreshActiveTab(reset: true)
    }

    // 用户决策：动态页插画/小说顶部头像条启动即从本地缓存同步水合，消除空白到出现的闪烁。
    func hydrateCachedAvatarStrips() {
        let scopeKey = activeScopeKey()
        let limit = avatarLimit()
        let store = PixAPRuntime.shared.feedArtistCacheStore
        illustArtists = store.resolvedAvatars(liveFeedArtists: [], scopeKey: scopeKey, media: .illustManga, limit: limit)
        novelArtists = store.resolvedAvatars(liveFeedArtists: [], scopeKey: scopeKey, media: .novel, limit: limit)
        illustArtistsByFilter.removeAll()
        novelArtistsByFilter.removeAll()
        let lang = PixAPRuntime.shared.settings.language
        illustAvatarStrip.configure(
            artists: illustArtists,
            selectedArtistId: selectedIllustArtist?.userId,
            language: lang,
            animated: false
        )
        novelAvatarStrip.configure(
            artists: novelArtists,
            selectedArtistId: selectedNovelArtist?.userId,
            language: lang,
            animated: false
        )
    }

    func selectDemoSubTab(_ index: Int) {
        if let tab = PrimaryTab(rawValue: index) {
            topTabBar.setSelectedIndex(tab.rawValue, animated: false)
            switchTab(to: tab)
        }
    }

    // MARK: - Setup

    private func buildIllustCollectionView() {
        bindAvatarStripCallbacks(illustAvatarStrip, media: .illustManga)
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = max(1, config.columns)
        illustCollectionView.backgroundColor = .clear
        illustCollectionView.alwaysBounceVertical = true
        illustCollectionView.contentInsetAdjustmentBehavior = .never
        illustCollectionView.dataSource = self
        illustCollectionView.delegate = self
        let pf = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] ip in
                guard let self, IllustSection(rawValue: ip.section) == .artworks, self.artworks.indices.contains(ip.item) else { return nil }
                return self.artworks[ip.item]
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        artworkPrefetcher = pf
        illustCollectionView.prefetchDataSource = pf
        illustCollectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        illustCollectionView.register(FeedArtistAvatarStripCollectionCell.self, forCellWithReuseIdentifier: FeedArtistAvatarStripCollectionCell.reuseID)
        illustCollectionView.translatesAutoresizingMaskIntoConstraints = false
        illustRefreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        illustCollectionView.refreshControl = illustRefreshControl
        view.addSubview(illustCollectionView)

        directDownloadHandler = ArtworkCardDirectDownloadLongPressHandler(collectionView: illustCollectionView) { [weak self] ip in
            guard let self, IllustSection(rawValue: ip.section) == .artworks, self.artworks.indices.contains(ip.item) else { return nil }
            return self.artworks[ip.item]
        }

        NSLayoutConstraint.activate([
            illustCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            illustCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            illustCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            illustCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildNovelView() {
        bindAvatarStripCallbacks(novelAvatarStrip, media: .novel)
        let host = UIHostingController(rootView: UnifiedNovelFeedListView(
            model: novelModel,
            avatarStrip: novelAvatarStrip,
            onTapNovel: { [weak self] novel in self?.openNovel(novel) },
            onTapAuthor: { [weak self] novel in self?.openAuthor(user: novel.user, sourceMode: .novel) },
            onTapSeries: { [weak self] sid in self?.openNovelSeries(sid) },
            onToggleBookmark: { [weak self] novel, isPrivate in self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate) },
            onRefresh: { [weak self] in
                guard let self else { return }
                self.fetchNovelFeed(reset: true)
                await self.novelFetchTask?.value
            },
            onRetry: { [weak self] in self?.fetchNovelFeed(reset: true) },
            onLoadMore: { [weak self] in self?.fetchNovelFeed(reset: false) },
            onScrollOffsetChanged: { [weak self] offsetPastTop in
                guard let self, self.selectedTab == .novel else { return }
                self.lastNovelScrollOffsetPastTop = offsetPastTop
                self.handleUnifiedScrollOffset(offsetPastTop: offsetPastTop)
            }
        ))
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.isHidden = true
        host.safeAreaRegions = []
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        novelHostController = host

        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildWatchlistCollectionView() {
        watchlistLayout.scrollDirection = .vertical
        watchlistLayout.minimumLineSpacing = 4
        watchlistCollectionView.backgroundColor = .clear
        watchlistCollectionView.alwaysBounceVertical = true
        watchlistCollectionView.contentInsetAdjustmentBehavior = .never
        watchlistCollectionView.dataSource = self
        watchlistCollectionView.delegate = self
        watchlistCollectionView.isHidden = true
        watchlistCollectionView.register(InfuseHorizontalShelfCollectionCell.self, forCellWithReuseIdentifier: InfuseHorizontalShelfCollectionCell.reuseID)
        watchlistCollectionView.translatesAutoresizingMaskIntoConstraints = false
        watchlistRefreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        watchlistCollectionView.refreshControl = watchlistRefreshControl
        view.addSubview(watchlistCollectionView)

        NSLayoutConstraint.activate([
            watchlistCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            watchlistCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            watchlistCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            watchlistCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildSubscriptionsView() {
        subscriptionFeedController.onOpenNovel = { [weak self] novel, allowAI in
            guard let self else { return }
            PixAPNovelZoomPresenter.present(
                novelId: novel.id,
                preloadedNovel: novel,
                allowAI: allowAI,
                from: self,
                sourceGroup: "sub_feed_novel"
            )
        }
        subscriptionFeedController.onOpenAuthor = { [weak self] user in
            self?.openAuthorProfile(
                userId: user.id,
                name: user.name,
                avatarRef: user.profileImageUrls.medium,
                initialFollowed: user.isFollowed ?? false,
                sourceMode: self?.subscriptionFeedController.activeListMode
            )
        }
        subscriptionFeedController.onOpenNovelSeries = { [weak self] sid in self?.openNovelSeries(sid) }
        subscriptionFeedController.onToggleNovelBookmark = { [weak self] novel, isPrivate in
            self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate)
        }
        subscriptionFeedController.onActiveScrollViewChanged = { [weak self] in
            guard let self, self.isLoggedIn, self.selectedTab == .subscriptions else { return }
            self.topTabBar.attach(to: self.activeScrollView())
        }
        addChild(subscriptionFeedController)
        subscriptionFeedController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(subscriptionFeedController.view)
        subscriptionFeedController.didMove(toParent: self)
        NSLayoutConstraint.activate([
            subscriptionFeedController.view.topAnchor.constraint(equalTo: view.topAnchor),
            subscriptionFeedController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            subscriptionFeedController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            subscriptionFeedController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private var availableTabs: [PrimaryTab] {
        PixAPRuntime.shared.settings.subscriptionListsEnabled
            ? [.illustManga, .novel, .watchlist, .subscriptions]
            : [.illustManga, .novel, .watchlist]
    }

    private func buildStatusAndGuestViews() {
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        errorStateView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(errorStateView)

        guestContainer.axis = .vertical
        guestContainer.alignment = .center
        guestContainer.spacing = 10
        guestContainer.isHidden = true
        guestContainer.translatesAutoresizingMaskIntoConstraints = false

        guestTitleLabel.font = .preferredFont(forTextStyle: .headline)
        guestTitleLabel.textAlignment = .center
        guestSubtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        guestSubtitleLabel.textColor = .secondaryLabel
        guestSubtitleLabel.textAlignment = .center
        guestSubtitleLabel.numberOfLines = 0

        var btnCfg = UIButton.Configuration.filled()
        btnCfg.cornerStyle = .capsule
        btnCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 24, bottom: 10, trailing: 24)
        guestLoginButton.configuration = btnCfg
        guestLoginButton.addTarget(self, action: #selector(handleLoginTap), for: .touchUpInside)

        guestContainer.addArrangedSubview(guestTitleLabel)
        guestContainer.addArrangedSubview(guestSubtitleLabel)
        guestContainer.addArrangedSubview(guestLoginButton)
        view.addSubview(guestContainer)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.topAnchor.constraint(equalTo: safe.topAnchor, constant: 150),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 90),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),

            guestContainer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            guestContainer.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            guestContainer.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            guestContainer.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),
        ])
    }

    private func buildTopAndFilterBars() {
        filterBarContainer.translatesAutoresizingMaskIntoConstraints = false
        filterBarContainer.backgroundColor = .clear
        view.addSubview(filterBarContainer)

        filterControl.preferredControlHeight = PixAPLayoutTokens.segmentHeightPage
        filterControl.horizontalItemPadding = 13
        filterControl.translatesAutoresizingMaskIntoConstraints = false
        filterControl.addTarget(self, action: #selector(handleFilterChanged), for: .valueChanged)
        filterBarContainer.addSubview(filterControl)

        let topC = filterBarContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 140)
        filterBarTopConstraint = topC
        let centerX = filterControl.centerXAnchor.constraint(equalTo: filterBarContainer.centerXAnchor)
        let leadX = filterControl.leadingAnchor.constraint(equalTo: filterBarContainer.leadingAnchor, constant: 16)
        filterCenterXConstraint = centerX
        filterLeadingConstraint = leadX
        leadX.isActive = false

        topTabBar.translatesAutoresizingMaskIntoConstraints = false
        topTabBar.onSelectTab = { [weak self] idx in
            guard let self, let next = PrimaryTab(rawValue: idx) else { return }
            self.subTabSwipeCoordinator?.cancelActiveTransition()
            self.switchTab(to: next)
        }
        topTabBar.onReselectCurrentTab = { [weak self] _ in self?.scrollToTop() }
        view.addSubview(topTabBar)

        NSLayoutConstraint.activate([
            topTabBar.topAnchor.constraint(equalTo: view.topAnchor),
            topTabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topTabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            topC,
            filterBarContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterBarContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            filterBarContainer.heightAnchor.constraint(equalToConstant: 44),

            centerX,
            filterControl.centerYAnchor.constraint(equalTo: filterBarContainer.centerYAnchor),
            filterControl.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),
        ])
    }

    // MARK: - Chrome & Layout

    func refreshLocalizedChrome() {
        let lang = PixAPRuntime.shared.settings.language
        let tabs = availableTabs
        if !tabs.contains(selectedTab) {
            switchTab(to: .illustManga)
        }
        let titles: [String] = tabs.map { tab in
            switch tab {
            case .illustManga:
                return PixAPL10n.text("tab_illust", language: lang, fallback: "插画")
            case .novel:
                return PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说")
            case .watchlist:
                return PixAPL10n.text("tab_watchlist", language: lang, fallback: "追更")
            case .subscriptions:
                return PixAPL10n.text("tab_subscriptions", language: lang, fallback: "订阅")
            }
        }
        topTabBar.configure(
            titles: titles,
            selectedIndex: selectedTab.rawValue,
            language: lang
        )
        syncFilterControlForActiveTab()
        subscriptionFeedController.refreshLocalizedChrome()

        guestTitleLabel.text = PixAPL10n.text("quick_view_guest_title", language: lang, fallback: "登录以查看动态")
        guestSubtitleLabel.text = PixAPL10n.text("quick_view_guest_subtitle", language: lang, fallback: "登录后可浏览关注画师新作与追更更新")
        var cfg = guestLoginButton.configuration
        cfg?.title = PixAPL10n.text("quick_view_login_button", language: lang, fallback: "登录 Pixiv")
        guestLoginButton.configuration = cfg
    }

    private func activeScrollView() -> UIScrollView? {
        switch selectedTab {
        case .illustManga: return illustCollectionView
        case .novel: return nil
        case .watchlist: return watchlistCollectionView
        case .subscriptions: return subscriptionFeedController.activeScrollViewForTopBar()
        }
    }

    private func activeCanvasView() -> UIView? {
        switch selectedTab {
        case .illustManga: return illustCollectionView
        case .novel: return novelHostController?.view
        case .watchlist: return watchlistCollectionView
        case .subscriptions: return subscriptionFeedController.view
        }
    }

    private func syncFilterControlForActiveTab() {
        let lang = PixAPRuntime.shared.settings.language
        if selectedTab == .watchlist {
            // 用户决策：动态-追更分栏配备可自动显隐的「全部 / 漫画 / 小说」筛选器（iPhone 居中 / iPad 靠左）。
            filterControl.configure(
                titles: [
                    PixAPL10n.text("all", language: lang, fallback: "全部"),
                    PixAPL10n.text("home_tab_manga", language: lang, fallback: "漫画"),
                    PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说"),
                ],
                selectedIndex: watchlistFilter.rawValue
            )
        } else {
            let activeFilter = selectedTab == .novel ? novelFilter : illustFilter
            filterControl.configure(
                titles: [
                    PixAPL10n.text("all", language: lang, fallback: "全部"),
                    PixAPL10n.text("public", language: lang, fallback: "公开"),
                    PixAPL10n.text("filter_private", language: lang, fallback: "私密"),
                    PixAPL10n.text("filter_friends", language: lang, fallback: "好友"),
                ],
                selectedIndex: activeFilter.rawValue
            )
        }
    }

    private func updateVisibleCanvas() {
        let showFeed = isLoggedIn
        guestContainer.isHidden = showFeed
        illustCollectionView.isHidden = !showFeed || selectedTab != .illustManga
        illustCollectionView.scrollsToTop = showFeed && selectedTab == .illustManga
        novelHostController?.view.isHidden = !showFeed || selectedTab != .novel
        watchlistCollectionView.isHidden = !showFeed || selectedTab != .watchlist
        watchlistCollectionView.scrollsToTop = showFeed && selectedTab == .watchlist
        subscriptionFeedController.view.isHidden = !showFeed || selectedTab != .subscriptions
        subscriptionFeedController.setActive(showFeed && selectedTab == .subscriptions)
        filterBarContainer.isHidden = !showFeed || selectedTab == .subscriptions
        if showFeed {
            topTabBar.attach(to: activeScrollView())
        }
        syncFilterControlForActiveTab()
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        topTabBar.updateTopSafeAreaInset(safe.top)
        let topBarBottom = safe.top + ProgressiveBlurTopTabBar.barContentHeight
        let systemLeft = max(0, safe.left - additional.left)
        let systemRight = max(0, safe.right - additional.right)
        let effectiveLeft = max(systemLeft, additional.left)

        // 用户决策：筛选器仅在 iPad 靠左，iPhone 居中。
        let isPadLayout = UIDevice.current.isPadOrMac(for: view.bounds.size)
        filterLeadingConstraint?.constant = effectiveLeft + PixAPLayoutTokens.pageSideInsetPad
        filterCenterXConstraint?.isActive = !isPadLayout
        filterLeadingConstraint?.isActive = isPadLayout

        let illustInsets = UIEdgeInsets(top: topBarBottom, left: 0, bottom: safe.bottom + 12, right: 0)
        if illustCollectionView.contentInset != illustInsets {
            illustCollectionView.contentInset = illustInsets
            illustCollectionView.verticalScrollIndicatorInsets = illustInsets
        }
        if abs(novelModel.topInset - topBarBottom) > 0.5 { novelModel.topInset = topBarBottom }
        if abs(novelModel.bottomInset - (safe.bottom + 12)) > 0.5 { novelModel.bottomInset = safe.bottom + 12 }
        let watchlistInsets = UIEdgeInsets(top: topBarBottom + 56, left: 0, bottom: safe.bottom + 12, right: 0)
        if watchlistCollectionView.contentInset != watchlistInsets {
            watchlistCollectionView.contentInset = watchlistInsets
            watchlistCollectionView.verticalScrollIndicatorInsets = watchlistInsets
        }

        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: isPadLayout)
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        let leadPad = effectiveLeft + side
        let trailPad = systemRight + side
        let wideNovel = view.bounds.width >= 680
        if abs(novelModel.horizontalLeadingInset - leadPad) > 0.5 { novelModel.horizontalLeadingInset = leadPad }
        if abs(novelModel.horizontalTrailingInset - trailPad) > 0.5 { novelModel.horizontalTrailingInset = trailPad }
        if novelModel.isWideLayout != wideNovel { novelModel.isWideLayout = wideNovel }
        if abs(novelModel.gridSpacing - spacing) > 0.5 { novelModel.gridSpacing = spacing }
        let sec = UIEdgeInsets(top: 0, left: leadPad, bottom: 8, right: trailPad)
        if waterfallLayout.sectionInsets != sec || waterfallLayout.columnSpacing != spacing {
            waterfallLayout.columnSpacing = spacing
            waterfallLayout.rowSpacing = spacing
            waterfallLayout.sectionInsets = sec
            waterfallLayout.invalidateLayout()
        }
        illustAvatarStrip.updateHorizontalInset(leadPad, trailing: trailPad)
        novelAvatarStrip.updateHorizontalInset(leadPad, trailing: trailPad)
        subscriptionFeedController.topBarBottomInset = topBarBottom
        subscriptionFeedController.bottomSafeInset = safe.bottom + 12
        subscriptionFeedController.horizontalLeadingInset = leadPad
        subscriptionFeedController.horizontalTrailingInset = trailPad
    }

    private func updateFilterBarPosition(scrollView: UIScrollView?, animated: Bool) {
        let topBarBottom = view.safeAreaInsets.top + ProgressiveBlurTopTabBar.barContentHeight
        if selectedTab == .watchlist {
            filterBarTopConstraint?.constant = topBarBottom + 6
            let offsetPastTop = scrollView.map { $0.contentOffset.y + $0.adjustedContentInset.top } ?? 0
            if offsetPastTop <= 18 {
                setFilterBarHidden(false, animated: animated)
            }
            return
        }
        let offsetPastTop: CGFloat
        if selectedTab == .novel {
            offsetPastTop = lastNovelScrollOffsetPastTop
        } else if let sv = scrollView {
            offsetPastTop = sv.contentOffset.y + sv.adjustedContentInset.top
        } else {
            offsetPastTop = 0
        }
        let restingGap: CGFloat = 10
        let naturalTop = topBarBottom + FeedArtistAvatarStripView.preferredHeight + restingGap - offsetPastTop
        filterBarTopConstraint?.constant = max(topBarBottom + 4, naturalTop)
        if offsetPastTop <= FeedArtistAvatarStripView.preferredHeight + restingGap {
            setFilterBarHidden(false, animated: animated)
        }
    }

    private func handleUnifiedScrollOffset(offsetPastTop: CGFloat) {
        let topBarBottom = view.safeAreaInsets.top + ProgressiveBlurTopTabBar.barContentHeight
        let delta = offsetPastTop - lastScrollOffsetY
        lastScrollOffsetY = offsetPastTop

        if selectedTab == .watchlist {
            filterBarTopConstraint?.constant = topBarBottom + 6
            if offsetPastTop <= 18 {
                setFilterBarHidden(false, animated: true)
            } else if delta > 6 {
                setFilterBarHidden(true, animated: true)
            } else if delta < -4 {
                setFilterBarHidden(false, animated: true)
            }
            return
        }
        let restingGap: CGFloat = 10
        let naturalTop = topBarBottom + FeedArtistAvatarStripView.preferredHeight + restingGap - offsetPastTop
        filterBarTopConstraint?.constant = max(topBarBottom + 4, naturalTop)

        if offsetPastTop <= FeedArtistAvatarStripView.preferredHeight + restingGap + 4 {
            setFilterBarHidden(false, animated: true)
        } else if delta > 6 {
            setFilterBarHidden(true, animated: true)
        } else if delta < -4 {
            setFilterBarHidden(false, animated: true)
        }
    }

    private func setFilterBarHidden(_ hidden: Bool, animated: Bool) {
        guard filterBarHiddenByScroll != hidden else { return }
        filterBarHiddenByScroll = hidden
        let apply = {
            self.filterBarContainer.alpha = hidden ? 0 : 1
            self.filterBarContainer.transform = hidden ? CGAffineTransform(translationX: 0, y: -14) : .identity
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.24, bounce: 0.04, animations: apply)
        } else {
            apply()
        }
    }

    // MARK: - UIScrollViewDelegate (Avatar Scroll-Away + Sticky Hide/Show Filter Bar)

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === activeScrollView() else { return }
        handleUnifiedScrollOffset(offsetPastTop: scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
    }

    // MARK: - Tab & Filter Switching

    private func switchTab(to tab: PrimaryTab) {
        guard tab != selectedTab else {
            scrollToTop()
            return
        }
        if selectedTab == .illustManga {
            artworkPrefetcher?.cancelAll()
        } else if selectedTab == .watchlist {
            for cell in watchlistCollectionView.visibleCells {
                (cell as? InfuseHorizontalShelfCollectionCell)?.shelfView.cancelInFlightImageLoads()
            }
        }
        selectedTab = tab
        illustCollectionView.transform = .identity
        novelHostController?.view.transform = .identity
        watchlistCollectionView.transform = .identity
        subscriptionFeedController.view.transform = .identity
        filterBarHiddenByScroll = false
        filterBarContainer.alpha = 1
        filterBarContainer.transform = .identity
        lastScrollOffsetY = 0
        loadingIndicator.stopAnimating()
        errorStateView.hide()
        updateVisibleCanvas()
        updateFilterBarPosition(scrollView: activeScrollView(), animated: false)
        switch tab {
        case .illustManga:
            if artworks.isEmpty { fetchIllustFeed(reset: true) } else { updateEmptyState() }
        case .novel:
            if novelModel.novels.isEmpty && !isFetchingNovel { fetchNovelFeed(reset: true) } else { updateEmptyState() }
        case .watchlist:
            if watchlistRows.isEmpty && !isFetchingWatchlist { fetchWatchlist() } else { updateEmptyState() }
        case .subscriptions:
            emptyLabel.isHidden = true
        }
    }

    @objc private func handleFilterChanged() {
        if selectedTab == .watchlist {
            guard let next = WatchlistFilter(rawValue: filterControl.selectedSegmentIndex),
                  next != watchlistFilter else { return }
            watchlistFilter = next
            setFilterBarHidden(false, animated: true)
            watchlistCollectionView.reloadData()
            updateEmptyState()
            preloadDisplayedWatchlistHead()
            return
        }
        guard let next = RestrictFilter(rawValue: filterControl.selectedSegmentIndex) else { return }
        if selectedTab == .novel {
            guard next != novelFilter else { return }
            novelFilter = next
            selectedNovelArtist = nil
            novelModel.novels = []
            novelModel.errorMessage = nil
            novelNextURL = nil
            if let cached = novelArtistsByFilter[next] {
                novelArtists = cached
                novelAvatarStrip.configure(
                    artists: novelArtists,
                    selectedArtistId: nil,
                    language: PixAPRuntime.shared.settings.language,
                    animated: true
                )
            }
            fetchNovelFeed(reset: true)
        } else if selectedTab == .illustManga {
            guard next != illustFilter else { return }
            illustFilter = next
            selectedIllustArtist = nil
            artworks = []
            artworkNextURL = nil
            restoreIllustDiskSnapshotIfAvailable()
            illustCollectionView.reloadData()
            illustCollectionView.layoutIfNeeded()
            if let cached = illustArtistsByFilter[next] {
                illustArtists = cached
                illustAvatarStrip.configure(
                    artists: illustArtists,
                    selectedArtistId: nil,
                    language: PixAPRuntime.shared.settings.language,
                    animated: true
                )
            } else {
                illustAvatarStrip.configure(
                    artists: illustArtists,
                    selectedArtistId: nil,
                    language: PixAPRuntime.shared.settings.language,
                    animated: false
                )
            }
            fetchIllustFeed(reset: true)
        }
    }

    @objc private func handleRefresh() { refreshActiveTab(reset: true) }
    @objc private func handleLoginTap() { onRequestLogin?() }

    @objc private func handleTranslationChanged() {
        guard isViewLoaded else { return }
        novelModel.revision &+= 1
        illustCollectionView.reloadData()
        for cell in watchlistCollectionView.visibleCells {
            (cell as? InfuseHorizontalShelfCollectionCell)?.shelfView.refreshVisibleCells()
        }
    }

    func refreshActiveTab(reset: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let logged = await PixAPRuntime.shared.auth.isLoggedIn()
            self.isLoggedIn = logged
            self.updateVisibleCanvas()
            guard logged else {
                self.loadingIndicator.stopAnimating()
                self.illustRefreshControl.endRefreshing()
                self.watchlistRefreshControl.endRefreshing()
                return
            }
            self.preloadFollowingCacheIfNeeded()
            switch self.selectedTab {
            case .illustManga: self.fetchIllustFeed(reset: reset)
            case .novel: self.fetchNovelFeed(reset: reset)
            case .watchlist: self.fetchWatchlist()
            case .subscriptions: self.subscriptionFeedController.refreshFromParent(force: reset)
            }
        }
    }

    func activeScopeKey() -> String {
        let s = PixAPRuntime.shared.auth.activeScopeSnapshot
        return "\(s.isDemoMode ? "demo" : "live"):\(s.userId ?? "guest")"
    }

    func avatarLimit() -> Int {
        UIDevice.current.isPadOrMac(for: view.bounds.size) ? 25 : 15
    }

    private func preloadFollowingCacheIfNeeded() {
        let scopeKey = activeScopeKey()
        Task {
            guard let uid = PixAPRuntime.shared.auth.activeScopeSnapshot.userId.flatMap(Int.init), uid > 0 else { return }
            let snap = await NativeCoreService.shared.fetchUserFollowingPage(userId: uid, restrict: "public", nextUrl: nil)
            let artists = snap.users.map {
                CachedFeedArtist(userId: $0.id, name: $0.name, avatarURL: $0.avatarUrl ?? $0.avatarPath ?? "")
            }
            PixAPRuntime.shared.feedArtistCacheStore.recordFollowingArtists(artists, scopeKey: scopeKey)
        }
    }
}

extension UnifiedFeedViewController: UICollectionViewDataSource, UICollectionViewDelegate, WaterfallLayoutDelegate, ArtworkZoomSourceProviding {
    // MARK: - Cold-Start Disk Snapshot Hydration (P1-06)

    private struct FeedDiskSnapshot: Codable, Sendable, FeedSnapshotFilterable {
        var artworks: [ArtworkCardItem]

        mutating func reapplyLiveContentFilter(allowAI: Bool) {
            artworks = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: allowAI)
        }
    }

    private func illustSnapshotSlot(for filter: RestrictFilter) -> String {
        "v3_quick_feed_illust_\(filter.apiRestrict)"
    }

    func restoreIllustDiskSnapshotIfAvailable() {
        guard selectedIllustArtist == nil else { return }
        if let snap = NativeFeedDiskCache.load(
            FeedDiskSnapshot.self,
            slot: illustSnapshotSlot(for: illustFilter),
            reapplyContentFilter: true,
            allowAI: false
        ), !snap.artworks.isEmpty {
            artworks = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: snap.artworks)
        }
    }

    // MARK: - Data Fetching

    func fetchIllustFeed(reset: Bool) {
        if reset {
            illustFetchTask?.cancel()
            illustAIFilterTasks.cancelAll()
            illustFetchGen += 1
            illustAutoBackfillCount = 0
            isFetchingIllust = true
            errorStateView.hide()
            emptyLabel.isHidden = true
            if artworks.isEmpty && selectedTab == .illustManga { loadingIndicator.startAnimating() }
        } else {
            guard !isFetchingIllust, let next = artworkNextURL, !next.isEmpty else { return }
            isFetchingIllust = true
        }
        let gen = illustFetchGen
        let filter = illustFilter
        let artistFilter = selectedIllustArtist
        let cursor = reset ? nil : artworkNextURL
        let expectedScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let scopeKey = activeScopeKey()
        let limit = avatarLimit()

        illustFetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let api = PixAPRuntime.shared.api
                let core = NativeCoreService.shared
                let mapped: [ArtworkCardItem]
                let nextURL: String?
                var liveArtists: [CachedFeedArtist] = []
                var widgetIllusts: [PixivIllust]?

                if let artist = artistFilter {
                    let page = await core.fetchUserWorksPage(userId: artist.userId, workType: "illust", nextUrl: cursor)
                    mapped = page.items.filter { !$0.isMuted }
                    nextURL = page.nextUrl
                } else {
                    let resp: PixivIllustsResponse = filter == .friends
                        ? try await api.getMyPixivIllusts(nextURL: cursor)
                        : try await api.getFollowIllusts(restrict: filter.apiRestrict, nextURL: cursor)
                    liveArtists = resp.illusts.map {
                        CachedFeedArtist(userId: $0.user.id, name: $0.user.name, avatarURL: $0.user.profileImageUrls.medium)
                    }
                    let filtered = await core.filterMuted(resp.illusts, allowAI: false)
                    if reset && (filter == .all || filter == .publicOnly) {
                        widgetIllusts = filtered
                    }
                    mapped = filtered.map { core.cardItem(from: $0) }
                    nextURL = resp.nextUrl
                }
                guard !Task.isCancelled else { return }

                if let widgetIllusts {
                    Task(priority: .utility) {
                        await PixAPRuntime.shared.widgetPublisher.publish(
                            sourceType: "follow_illust",
                            illusts: widgetIllusts,
                            expectedScope: expectedScope
                        )
                    }
                }

                await MainActor.run {
                    guard self.illustFetchGen == gen,
                          PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                    self.isFetchingIllust = false
                    if self.selectedTab == .illustManga { self.loadingIndicator.stopAnimating() }
                    self.illustRefreshControl.endRefreshing()
                    self.artworkNextURL = nextURL
                    let newlyAdded: [ArtworkCardItem]
                    var shouldCrossfadeAvatars = false
                    if reset && artistFilter == nil {
                        if filter != .friends {
                            PixAPRuntime.shared.feedArtistCacheStore.recordFeedArtists(
                                liveArtists, scopeKey: scopeKey, media: .illustManga
                            )
                        }
                        self.illustArtists = PixAPRuntime.shared.feedArtistCacheStore.resolvedAvatars(
                            liveFeedArtists: liveArtists, scopeKey: scopeKey, media: .illustManga, limit: limit
                        )
                        self.illustArtistsByFilter[filter] = self.illustArtists
                        shouldCrossfadeAvatars = true
                    }
                    if reset {
                        self.artworks = mapped
                        newlyAdded = mapped
                        if artistFilter == nil && !self.artworks.isEmpty {
                            NativeFeedDiskCache.save(
                                FeedDiskSnapshot(artworks: Array(self.artworks.prefix(40))),
                                slot: self.illustSnapshotSlot(for: filter)
                            )
                        }
                        self.waterfallLayout.invalidateLayout()
                        self.illustCollectionView.reloadData()
                        self.illustCollectionView.layoutIfNeeded()
                        if shouldCrossfadeAvatars {
                            self.illustAvatarStrip.configure(
                                artists: self.illustArtists,
                                selectedArtistId: self.selectedIllustArtist?.userId,
                                language: PixAPRuntime.shared.settings.language,
                                animated: true
                            )
                        }
                    } else {
                        let oldCount = self.artworks.count
                        let existing = Set(self.artworks.map(\.id))
                        let fresh = mapped.filter { !existing.contains($0.id) }
                        newlyAdded = fresh
                        self.artworks.append(contentsOf: fresh)
                        if oldCount > 0,
                           !fresh.isEmpty,
                           self.illustCollectionView.window != nil,
                           self.illustCollectionView.numberOfSections == IllustSection.allCases.count,
                           self.illustCollectionView.numberOfItems(inSection: IllustSection.artworks.rawValue) == oldCount {
                            let paths = (oldCount..<self.artworks.count).map {
                                IndexPath(item: $0, section: IllustSection.artworks.rawValue)
                            }
                            self.waterfallLayout.markNextUpdateAsPureTailAppend()
                            UIView.performWithoutAnimation {
                                self.illustCollectionView.performBatchUpdates {
                                    self.illustCollectionView.insertItems(at: paths)
                                }
                            }
                        } else if !fresh.isEmpty {
                            self.waterfallLayout.invalidateLayout()
                            self.illustCollectionView.reloadData()
                        }
                    }
                    self.activeIllustPager?.updateItems(self.artworks)
                    self.updateEmptyState()
                    if !newlyAdded.isEmpty {
                        self.illustAIFilterTasks.track(
                            SmartWorkAIFilterRunner.schedule(artworks: newlyAdded) { [weak self] blockedIDs in
                                guard let self, self.illustFetchGen == gen else { return }
                                if self.selectedTab == .illustManga {
                                    let removed = ViewportSafeCollectionRemoval.apply(
                                        blockedIDs: blockedIDs,
                                        idOf: \.id,
                                        section: IllustSection.artworks.rawValue,
                                        currentItems: self.artworks,
                                        collectionView: self.illustCollectionView,
                                        waterfallLayout: self.waterfallLayout,
                                        commitItems: { self.artworks = $0 }
                                    )
                                    if !removed.isEmpty {
                                        self.activeIllustPager?.updateItems(self.artworks)
                                        self.updateEmptyState()
                                    }
                                } else {
                                    self.artworks.removeAll { blockedIDs.contains($0.id) }
                                    self.waterfallLayout.invalidateLayout()
                                    self.illustCollectionView.reloadData()
                                    self.activeIllustPager?.updateItems(self.artworks)
                                }
                            }
                        )
                    }
                    // Auto-backfill up to 2 pages when content filtering leaves fewer items than a full viewport.
                    if let next = self.artworkNextURL, !next.isEmpty, self.illustAutoBackfillCount < 2 {
                        self.illustCollectionView.layoutIfNeeded()
                        let contentH = self.illustCollectionView.collectionViewLayout.collectionViewContentSize.height
                        let viewportH = max(self.illustCollectionView.bounds.height, self.view.bounds.height)
                        let minItems = max(1, self.config.columns) * 3
                        if self.artworks.count < minItems || (viewportH > 0 && contentH < viewportH + 120) {
                            self.illustAutoBackfillCount += 1
                            self.fetchIllustFeed(reset: false)
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.illustFetchGen == gen else { return }
                    self.isFetchingIllust = false
                    if self.selectedTab == .illustManga { self.loadingIndicator.stopAnimating() }
                    self.illustRefreshControl.endRefreshing()
                    if self.artworks.isEmpty && self.selectedTab == .illustManga {
                        self.errorStateView.show(message: error.localizedDescription) { [weak self] in
                            self?.fetchIllustFeed(reset: true)
                        }
                    }
                }
            }
        }
    }

    func fetchNovelFeed(reset: Bool) {
        if reset {
            novelFetchTask?.cancel()
            novelAIFilterTasks.cancelAll()
            novelFetchGen += 1
            isFetchingNovel = true
            novelModel.isLoading = true
            novelModel.errorMessage = nil
            novelModel.hasMore = false
        } else {
            guard !isFetchingNovel, let next = novelNextURL, !next.isEmpty else { return }
            isFetchingNovel = true
            novelModel.isLoading = true
        }
        let gen = novelFetchGen
        let filter = novelFilter
        let artistFilter = selectedNovelArtist
        let cursor = reset ? nil : novelNextURL
        let scopeKey = activeScopeKey()
        let limit = avatarLimit()

        novelFetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let api = PixAPRuntime.shared.api
                let resp: PixivNovelListResponse
                if let artist = artistFilter {
                    resp = try await api.getUserNovels(userId: artist.userId, nextURL: cursor)
                } else if filter == .friends {
                    resp = try await api.getMyPixivNovels(nextURL: cursor)
                } else {
                    resp = try await api.getNovelFollow(restrict: filter.apiRestrict, nextURL: cursor)
                }
                guard !Task.isCancelled else { return }
                let liveArtists = resp.novels.map {
                    CachedFeedArtist(userId: $0.user.id, name: $0.user.name, avatarURL: $0.user.profileImageUrls.medium)
                }
                let visible = NovelContentFilter.filterDiscoveryNovels(resp.novels, allowAI: false)
                await MainActor.run {
                    guard self.novelFetchGen == gen else { return }
                    self.isFetchingNovel = false
                    self.novelModel.isLoading = false
                    self.novelNextURL = resp.nextUrl
                    self.novelModel.hasMore = !resp.novels.isEmpty && (resp.nextUrl?.isEmpty == false)
                    let newlyAdded: [PixivNovel]
                    if reset {
                        self.novelModel.viewportTracker.reset()
                        self.novelModel.novels = visible
                        newlyAdded = visible
                    } else {
                        let existing = Set(self.novelModel.novels.map(\.id))
                        let fresh = visible.filter { !existing.contains($0.id) }
                        newlyAdded = fresh
                        self.novelModel.novels.append(contentsOf: fresh)
                    }
                    if reset && artistFilter == nil {
                        if filter != .friends {
                            PixAPRuntime.shared.feedArtistCacheStore.recordFeedArtists(
                                liveArtists, scopeKey: scopeKey, media: .novel
                            )
                        }
                        self.novelArtists = PixAPRuntime.shared.feedArtistCacheStore.resolvedAvatars(
                            liveFeedArtists: liveArtists, scopeKey: scopeKey, media: .novel, limit: limit
                        )
                        self.novelArtistsByFilter[filter] = self.novelArtists
                        self.novelAvatarStrip.configure(
                            artists: self.novelArtists,
                            selectedArtistId: self.selectedNovelArtist?.userId,
                            language: PixAPRuntime.shared.settings.language,
                            animated: true
                        )
                    }
                    self.updateEmptyState()
                    if !newlyAdded.isEmpty {
                        self.novelAIFilterTasks.track(
                            SmartWorkAIFilterRunner.schedule(novels: newlyAdded) { [weak self] blockedIDs in
                                guard let self, self.novelFetchGen == gen else { return }
                                let plan = self.novelModel.viewportTracker.planRemoval(
                                    blockedIDs: blockedIDs,
                                    orderedIDs: self.novelModel.novels.map(\.id)
                                )
                                let removable = plan.allRemovable
                                guard !removable.isEmpty else { return }
                                if plan.shouldAnimate && !UIAccessibility.isReduceMotionEnabled {
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        self.novelModel.novels.removeAll { removable.contains($0.id) }
                                    }
                                } else {
                                    var tx = Transaction()
                                    tx.disablesAnimations = true
                                    withTransaction(tx) {
                                        self.novelModel.novels.removeAll { removable.contains($0.id) }
                                    }
                                }
                                self.updateEmptyState()
                            }
                        )
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.novelFetchGen == gen else { return }
                    self.isFetchingNovel = false
                    self.novelModel.isLoading = false
                    self.novelModel.hasMore = false
                    if self.novelModel.novels.isEmpty {
                        self.novelModel.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    func fetchWatchlist(reset: Bool = true) {
        if reset {
            watchlistFetchTask?.cancel()
            watchlistFetchGen += 1
            isFetchingWatchlist = true
            isLoadingMoreWatchlist = false
            watchlistEpisodeStates.removeAll()
            errorStateView.hide()
            emptyLabel.isHidden = true
            if watchlistRows.isEmpty && selectedTab == .watchlist { loadingIndicator.startAnimating() }
        } else {
            guard !isFetchingWatchlist, !isLoadingMoreWatchlist,
                  (watchlistMangaNextURL?.isEmpty == false || watchlistNovelNextURL?.isEmpty == false) else { return }
            isLoadingMoreWatchlist = true
        }
        let gen = watchlistFetchGen
        let expectedScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let mangaCursor = reset ? nil : watchlistMangaNextURL
        let novelCursor = reset ? nil : watchlistNovelNextURL
        let fetchManga = reset || (mangaCursor?.isEmpty == false)
        let fetchNovel = reset || (novelCursor?.isEmpty == false)

        watchlistFetchTask = Task { [weak self] in
            guard let self else { return }
            let api = PixAPRuntime.shared.api

            let mangaResult: Result<PixivWatchlistMangaResponse, Error>?
            if fetchManga {
                do {
                    mangaResult = .success(try await api.getWatchlistManga(nextURL: mangaCursor))
                } catch {
                    mangaResult = .failure(error)
                }
            } else {
                mangaResult = nil
            }

            let novelResult: Result<PixivNovelWatchlistResponse, Error>?
            if fetchNovel {
                do {
                    novelResult = .success(try await api.getWatchlistNovel(nextURL: novelCursor))
                } catch {
                    novelResult = .failure(error)
                }
            } else {
                novelResult = nil
            }
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard self.watchlistFetchGen == gen,
                      PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                self.isFetchingWatchlist = false
                self.isLoadingMoreWatchlist = false
                if self.selectedTab == .watchlist { self.loadingIndicator.stopAnimating() }
                self.watchlistRefreshControl.endRefreshing()

                var anySuccess = false
                var firstError: Error?

                if let mangaResult {
                    switch mangaResult {
                    case .success(let resp):
                        anySuccess = true
                        self.watchlistMangaNextURL = resp.nextUrl
                        if reset {
                            self.watchlistMangaSeries = resp.series
                        } else {
                            let seen = Set(self.watchlistMangaSeries.map(\.id))
                            self.watchlistMangaSeries.append(contentsOf: resp.series.filter { !seen.contains($0.id) })
                        }
                    case .failure(let err):
                        firstError = firstError ?? err
                    }
                }
                if let novelResult {
                    switch novelResult {
                    case .success(let resp):
                        anySuccess = true
                        self.watchlistNovelNextURL = resp.nextUrl
                        if reset {
                            self.watchlistNovelSeries = resp.series
                        } else {
                            let seen = Set(self.watchlistNovelSeries.map(\.id))
                            self.watchlistNovelSeries.append(contentsOf: resp.series.filter { !seen.contains($0.id) })
                        }
                    case .failure(let err):
                        firstError = firstError ?? err
                    }
                }

                if anySuccess {
                    // Preserve already-loaded episode caches on pagination append; reset clears them cleanly.
                    var existingByKey: [String: WatchlistRow] = [:]
                    if !reset {
                        for row in self.watchlistRows { existingByKey[row.key] = row }
                    }
                    let mangaRows: [WatchlistRow] = self.watchlistMangaSeries.map { s in
                        let k = "m_\(s.id)"
                        return existingByKey[k] ?? .manga(s, episodes: [], loading: false)
                    }
                    let novelRows: [WatchlistRow] = self.watchlistNovelSeries.map { s in
                        let k = "n_\(s.id)"
                        return existingByKey[k] ?? .novel(s, episodes: [], loading: false)
                    }
                    self.watchlistRows = mangaRows + novelRows
                    self.watchlistCollectionView.reloadData()
                    self.updateEmptyState()
                    self.preloadDisplayedWatchlistHead()
                } else if let err = firstError {
                    if self.watchlistRows.isEmpty && self.selectedTab == .watchlist {
                        self.errorStateView.show(message: err.localizedDescription) { [weak self] in
                            self?.fetchWatchlist(reset: true)
                        }
                    } else if reset {
                        NativeHUD.showError(err.localizedDescription)
                    }
                }
            }
        }
    }

    func preloadDisplayedWatchlistHead() {
        for row in displayedWatchlistRows.prefix(3) {
            loadWatchlistEpisodesIfNeeded(for: row.key)
        }
    }

    private func reloadDisplayedWatchlistRow(forKey key: String) {
        if let dispIdx = displayedWatchlistRows.firstIndex(where: { $0.key == key }) {
            watchlistCollectionView.reloadItems(at: [IndexPath(item: dispIdx, section: 0)])
        }
    }

    private func loadWatchlistEpisodesIfNeeded(for key: String) {
        let state = watchlistEpisodeStates[key] ?? .idle
        guard state == .idle,
              let idx = watchlistRows.firstIndex(where: { $0.key == key }) else { return }
        let gen = watchlistFetchGen
        let expectedScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        watchlistEpisodeStates[key] = .loading

        switch watchlistRows[idx] {
        case .manga(let series, _, _):
            watchlistRows[idx] = .manga(series, episodes: [], loading: true)
            Task { [weak self] in
                guard let self else { return }
                do {
                    let resp = try await PixAPRuntime.shared.api.getIllustSeries(seriesId: series.id)
                    let core = NativeCoreService.shared
                    // P0-03: Apply full mute & 4-dimension content filter BEFORE capping to 10 episodes.
                    let filtered = await core.filterMuted(resp.illusts, allowAI: true)
                    let cards = Array(filtered.prefix(10)).map { core.cardItem(from: $0, allowAI: true) }
                    await MainActor.run {
                        guard self.watchlistFetchGen == gen,
                              PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                        self.watchlistEpisodeStates[key] = .loaded
                        guard let cur = self.watchlistRows.firstIndex(where: { $0.key == key }) else { return }
                        self.watchlistRows[cur] = .manga(series, episodes: cards, loading: false)
                        self.reloadDisplayedWatchlistRow(forKey: key)
                    }
                } catch {
                    await MainActor.run {
                        guard self.watchlistFetchGen == gen else { return }
                        self.watchlistEpisodeStates[key] = .failed
                        guard let cur = self.watchlistRows.firstIndex(where: { $0.key == key }) else { return }
                        self.watchlistRows[cur] = .manga(series, episodes: [], loading: false)
                        self.reloadDisplayedWatchlistRow(forKey: key)
                    }
                }
            }
        case .novel(let series, _, _):
            watchlistRows[idx] = .novel(series, episodes: [], loading: true)
            Task { [weak self] in
                guard let self else { return }
                do {
                    let resp = try await PixAPRuntime.shared.api.getNovelSeries(seriesId: series.id)
                    let core = NativeCoreService.shared
                    // P0-03: Apply full NovelContentFilter & per-work coverMaskMode BEFORE capping to 10 episodes.
                    let filtered = NovelContentFilter.filterNovels(resp.novels, allowAI: true)
                    let cards: [InfuseNovelShelfCard] = Array(filtered.prefix(10)).map { nov in
                        let (p, u) = core.resolveLocalOrRemote(nov.imageUrls.medium)
                        let maskMode = NovelContentFilter.coverMaskMode(for: nov, allowAI: true)
                        return InfuseNovelShelfCard(
                            id: nov.id, title: nov.title, authorName: nov.user.name,
                            coverURL: u, coverPath: p, progress: nil,
                            badgeText: "\(nov.textLength)字", isNsfw: nov.xRestrict > 0,
                            coverMaskMode: maskMode
                        )
                    }
                    await MainActor.run {
                        guard self.watchlistFetchGen == gen,
                              PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                        self.watchlistEpisodeStates[key] = .loaded
                        guard let cur = self.watchlistRows.firstIndex(where: { $0.key == key }) else { return }
                        self.watchlistRows[cur] = .novel(series, episodes: cards, loading: false)
                        self.reloadDisplayedWatchlistRow(forKey: key)
                    }
                } catch {
                    await MainActor.run {
                        guard self.watchlistFetchGen == gen else { return }
                        self.watchlistEpisodeStates[key] = .failed
                        guard let cur = self.watchlistRows.firstIndex(where: { $0.key == key }) else { return }
                        self.watchlistRows[cur] = .novel(series, episodes: [], loading: false)
                        self.reloadDisplayedWatchlistRow(forKey: key)
                    }
                }
            }
        }
    }

    func bindAvatarStripCallbacks(_ strip: FeedArtistAvatarStripView, media: FeedAvatarMediaKind) {
        strip.onSelectAllFeed = { [weak self] in
            guard let self else { return }
            let lang = PixAPRuntime.shared.settings.language
            if media == .illustManga {
                self.selectedIllustArtist = nil
                self.illustAvatarStrip.configure(artists: self.illustArtists, selectedArtistId: nil, language: lang, animated: false)
                self.fetchIllustFeed(reset: true)
            } else {
                self.selectedNovelArtist = nil
                self.novelAvatarStrip.configure(artists: self.novelArtists, selectedArtistId: nil, language: lang, animated: false)
                self.fetchNovelFeed(reset: true)
            }
        }
        strip.onSelectArtist = { [weak self] artist in
            guard let self else { return }
            let lang = PixAPRuntime.shared.settings.language
            if media == .illustManga {
                self.selectedIllustArtist = artist
                self.illustAvatarStrip.configure(artists: self.illustArtists, selectedArtistId: artist.userId, language: lang, animated: false)
                self.fetchIllustFeed(reset: true)
            } else {
                self.selectedNovelArtist = artist
                self.novelAvatarStrip.configure(artists: self.novelArtists, selectedArtistId: artist.userId, language: lang, animated: false)
                self.fetchNovelFeed(reset: true)
            }
        }
        strip.onOpenArtistProfile = { [weak self, weak strip] artist in
            let mode: SubscriptionListMode = (media == .novel) ? .novel : .illust
            self?.openAuthorProfile(userId: artist.userId, name: artist.name, avatarRef: artist.avatarURL, sourceMode: mode) {
                strip?.sourceAvatarView(forUserId: artist.userId)
            }
        }
        strip.onTapAllFollowing = { [weak self] in
            self?.openAllFollowing()
        }
    }

    private func openAllFollowing() {
        Task { @MainActor [weak self] in
            guard let self,
                  let uid = PixAPRuntime.shared.auth.activeScopeSnapshot.userId.flatMap(Int.init), uid > 0 else {
                self?.onRequestLogin?()
                return
            }
            let name = (await PixAPRuntime.shared.auth.activeAccount()?.name) ?? ""
            let vc = UserFollowingListViewController(userId: uid, userName: name, isMe: true, mode: .following)
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .fullScreen
            nav.enableSystemEdgeSwipeBack()
            self.present(nav, animated: true)
        }
    }

    func openAuthor(user: PixivUser, sourceMode: SubscriptionListMode? = nil, sourceProvider: (() -> UIView?)? = nil) {
        openAuthorProfile(userId: user.id, name: user.name, avatarRef: user.profileImageUrls.medium, sourceMode: sourceMode, sourceProvider: sourceProvider)
    }

    private func openAuthorProfile(
        userId: Int,
        name: String,
        avatarRef: String?,
        initialFollowed: Bool = true,
        sourceMode: SubscriptionListMode? = nil,
        sourceProvider: (() -> UIView?)? = nil
    ) {
        guard userId > 0 else { return }
        let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(avatarRef)
        let vc = UserProfileViewController(userId: userId, initialName: name, initialAvatarPath: p, initialAvatarUrl: u, initialFollowed: initialFollowed, entrySourceMode: sourceMode)
        PixAPProfileZoomPresenter.present(vc, userId: userId, from: self, explicitSourceProvider: sourceProvider)
    }

    func openNovel(_ novel: PixivNovel) {
        PixAPNovelZoomPresenter.present(novelId: novel.id, preloadedNovel: novel, from: self, sourceGroup: "feed_novel")
    }

    func openNovelSeries(_ seriesId: Int, sourceProvider: (() -> UIView?)? = nil) {
        guard seriesId > 0 else { return }
        PixAPSeriesZoomPresenter.presentNovelSeries(seriesId: seriesId, from: self, sourceViewProvider: sourceProvider)
    }

    private func openMangaSeries(seriesId: Int, title: String, sourceProvider: (() -> UIView?)? = nil) {
        PixAPSeriesZoomPresenter.presentMangaSeries(
            seriesId: seriesId, title: title, initialWatchlisted: true, from: self, sourceViewProvider: sourceProvider
        )
    }

    func updateEmptyState() {
        let lang = PixAPRuntime.shared.settings.language
        let empty: Bool
        let fetching: Bool
        switch selectedTab {
        case .illustManga:
            empty = artworks.isEmpty
            fetching = isFetchingIllust
        case .novel:
            emptyLabel.isHidden = true
            return
        case .watchlist:
            empty = displayedWatchlistRows.isEmpty
            fetching = isFetchingWatchlist
        case .subscriptions:
            emptyLabel.isHidden = true
            return
        }
        emptyLabel.text = PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵")
        emptyLabel.isHidden = !isLoggedIn || !empty || fetching || !errorStateView.isHidden
    }

    func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    @objc func handleCoreChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        if note.name == .pixapSettingsDidChange {
            let cat = AppSettingsStore.changeCategory(from: note)
            if cat.contains(.language) || cat.contains(.other) {
                refreshLocalizedChrome()
                novelModel.revision &+= 1
            }
            if cat.requiresLayoutRefresh && !cat.requiresFeedRefetch {
                config = liveDisplayConfig()
                waterfallLayout.defaultColumns = max(1, config.columns)
                waterfallLayout.invalidateLayout()
                illustCollectionView.reloadData()
                return
            }
            guard cat.requiresFeedRefetch else { return }
        }
        if view.window != nil {
            refreshActiveTab(reset: true)
        } else {
            pendingRefetch = true
        }
    }

    @objc func handleBookmarkDidChange(_ note: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: note) else { return }
        if FeedBookmarkSyncTracker.patch(
            items: &artworks, id: event.illustId, isBookmarked: event.isBookmarked,
            collectionView: illustCollectionView, section: IllustSection.artworks.rawValue
        ) {
            activeIllustPager?.updateItems(artworks)
        }
        for rIdx in watchlistRows.indices {
            if case .manga(let series, var eps, let loading) = watchlistRows[rIdx],
               let eIdx = eps.firstIndex(where: { $0.id == event.illustId }),
               eps[eIdx].isBookmarked != event.isBookmarked {
                eps[eIdx] = eps[eIdx].withBookmarked(event.isBookmarked)
                watchlistRows[rIdx] = .manga(series, episodes: eps, loading: loading)
                reloadDisplayedWatchlistRow(forKey: "m_\(series.id)")
                activeWatchlistPager?.updateItems(eps)
            }
        }
    }

    @objc func handleNovelBookmarkDidChange(_ note: Notification) {
        guard let nid = note.userInfo?["novelId"] as? Int,
              let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
        for idx in novelModel.novels.indices where novelModel.novels[idx].id == nid {
            novelModel.novels[idx].isBookmarked = bookmarked
        }
    }

    private func toggleArtworkBookmark(id: Int, forcePrivate: Bool? = nil, showPrivateTip: Bool = false) {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self, let idx = self.artworks.firstIndex(where: { $0.id == id }) else { return }
            let old = self.artworks[idx]
            let next = forcePrivate == true ? true : !old.isBookmarked
            let ticket = self.bookmarkSync.beginLocalRequest(id: id, baseline: old.isBookmarked)
            self.artworks[idx] = old.withBookmarked(next)
            let ip = IndexPath(item: idx, section: IllustSection.artworks.rawValue)
            (self.illustCollectionView.cellForItem(at: ip) as? ArtworkGridCell)?.updateBookmarked(next, animated: true)
            PixAPHaptics.impact(.light)
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id, currentlyBookmarked: old.isBookmarked, forcePrivate: forcePrivate, expectedScope: scope
            )
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            guard decision.shouldApply else { return }
            if !decision.showError {
                if showPrivateTip && forcePrivate == true && decision.targetState { PrivateBookmarkFeedback.showPrivateBookmarkedTip() }
            } else {
                FeedBookmarkSyncTracker.patch(
                    items: &self.artworks, id: id, isBookmarked: decision.targetState,
                    collectionView: self.illustCollectionView, section: IllustSection.artworks.rawValue
                )
            }
        }
    }

    func toggleNovelBookmark(novel: PixivNovel, isPrivate: Bool) {
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        Task {
            let target = isPrivate ? true : !novel.isBookmarked
            do {
                try await rt.api.setNovelBookmark(
                    novelId: novel.id, bookmarked: target, restrict: isPrivate ? "private" : "public", expectedScope: expectedScope
                )
                if target {
                    NativeCoreService.shared.silentlyIndexBookmarkedNovelTags(
                        novelId: novel.id, tags: novel.tags, isBookmarked: true, expectedScope: expectedScope, runtime: rt
                    )
                } else {
                    NativeCoreService.shared.silentlyRemoveNovelBookmarkIndex(
                        novelId: novel.id, expectedScope: expectedScope, runtime: rt
                    )
                }
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .pixapNovelBookmarkDidChange, object: nil,
                        userInfo: ["novelId": novel.id, "bookmarked": target, "restrict": isPrivate ? "private" : "public"]
                    )
                    if isPrivate && target { PrivateBookmarkFeedback.showPrivateBookmarkedTip() }
                }
            } catch {
                await MainActor.run { NativeHUD.showError(error.localizedDescription) }
            }
        }
    }

    // MARK: - UICollectionViewDataSource / Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        collectionView === illustCollectionView ? IllustSection.allCases.count : 1
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if collectionView === watchlistCollectionView { return displayedWatchlistRows.count }
        switch IllustSection(rawValue: section) {
        case .avatarStrip: return 1
        case .artworks: return artworks.count
        case .none: return 0
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if collectionView === watchlistCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: InfuseHorizontalShelfCollectionCell.reuseID, for: indexPath
            ) as! InfuseHorizontalShelfCollectionCell
            let row = displayedWatchlistRows[indexPath.item]
            let settings = PixAPRuntime.shared.settings
            let isWide = view.bounds.width >= 600
            let additional = additionalSafeAreaInsets.left
            let effectiveLeft = max(max(0, view.safeAreaInsets.left - additional), additional)
            let side = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
            let systemRight = max(0, view.safeAreaInsets.right - additionalSafeAreaInsets.right)
            cell.shelfView.updateHorizontalInset(effectiveLeft + side, trailing: systemRight + side)
            switch row {
            case .manga(let series, let episodes, let loading):
                let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(series.user.profileImageUrls.medium)
                cell.shelfView.configure(
                    header: InfuseShelfHeaderConfig(
                        title: series.title,
                        subtitle: series.user.name,
                        avatarURL: u, avatarPath: p, showsChevron: true,
                        translatableTitle: true
                    ),
                    items: episodes.map { .artwork($0) },
                    tileSize: isWide ? PixAPLayoutTokens.shelfTileSizeWide : PixAPLayoutTokens.shelfTileSizePhone,
                    adaptiveAspectWidth: true,
                    nsfwMode: settings.nsfwDisplayMode.rawValue,
                    showAIBadge: settings.feedAIBadge,
                    pureImageMode: config.pureImageMode,
                    hideCardAuthorName: true,
                    hasMore: episodes.isEmpty, isLoadingMore: loading
                )
                cell.shelfView.onTapHeader = { [weak self, weak cell] in
                    self?.openMangaSeries(seriesId: series.id, title: series.title) { cell?.shelfView.headerTransitionView }
                }
                cell.shelfView.onTapAvatar = { [weak self, weak cell] in
                    self?.openAuthor(user: series.user, sourceMode: .illust) { cell?.shelfView.avatarTransitionView }
                }
                cell.shelfView.onToggleArtworkBookmark = { [weak self] art in
                    self?.toggleWatchlistArtworkBookmark(id: art.id)
                }
                cell.shelfView.onPrivateArtworkBookmark = { [weak self] art in
                    self?.toggleWatchlistArtworkBookmark(id: art.id, forcePrivate: true, showPrivateTip: true)
                }
                cell.shelfView.onSelectArtwork = { [weak self] _, idx in
                    guard let self, episodes.indices.contains(idx),
                          self.presentedViewController == nil, !self.isBeingDismissed, self.transitionCoordinator == nil else { return }
                    let pager = ArtworkPagerViewController(
                        items: episodes, initialIndex: idx,
                        nsfwMode: self.config.effectiveNsfwMode, zoomSource: self
                    )
                    pager.modalPresentationStyle = .fullScreen
                    let zoomOptions = pager.makeZoomOptions()
                    pager.preferredTransition = .zoom(options: zoomOptions) { [weak self, weak pager] _ in
                        guard let self, let pager else { return nil }
                        return self.sourceImageView(forArtworkID: pager.currentArtworkID)
                    }
                    self.activeWatchlistPager = pager
                    self.present(pager, animated: true)
                }
            case .novel(let series, let episodes, let loading):
                let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(series.user?.profileImageUrls.medium)
                let authorBase = series.user?.name ?? ""
                cell.shelfView.configure(
                    header: InfuseShelfHeaderConfig(
                        title: series.title,
                        subtitle: authorBase.isEmpty ? nil : authorBase,
                        avatarURL: u, avatarPath: p, showsChevron: true,
                        translatableTitle: true
                    ),
                    items: episodes.map { .novel($0) },
                    tileSize: isWide ? PixAPLayoutTokens.shelfTileSizeWide : PixAPLayoutTokens.shelfTileSizePhone,
                    nsfwMode: settings.nsfwDisplayMode.rawValue,
                    hideCardAuthorName: true,
                    hasMore: episodes.isEmpty, isLoadingMore: loading
                )
                cell.shelfView.onTapHeader = { [weak self, weak cell] in
                    self?.openNovelSeries(series.id) { cell?.shelfView.headerTransitionView }
                }
                if let user = series.user {
                    cell.shelfView.onTapAvatar = { [weak self, weak cell] in
                        self?.openAuthor(user: user, sourceMode: .novel) { cell?.shelfView.avatarTransitionView }
                    }
                }
                cell.shelfView.onSelectNovel = { [weak self] card, _ in
                    guard let self else { return }
                    PixAPNovelZoomPresenter.present(
                        novelId: card.id,
                        preloadedNovel: nil,
                        allowAI: true,
                        from: self,
                        explicitSourceProvider: { [weak self] in self?.sourceNovelView(forNovelID: card.id) }
                    )
                }
            }
            return cell
        }

        switch IllustSection(rawValue: indexPath.section) {
        case .avatarStrip:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: FeedArtistAvatarStripCollectionCell.reuseID, for: indexPath
            ) as! FeedArtistAvatarStripCollectionCell
            cell.host(illustAvatarStrip)
            illustAvatarStrip.updateHorizontalInset(waterfallLayout.sectionInsets.left, trailing: waterfallLayout.sectionInsets.right)
            return cell

        case .artworks:
            let item = artworks[indexPath.item]
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier, for: indexPath
            ) as! ArtworkGridCell
            cell.configure(
                with: item, config: config,
                onToggleBookmark: { [weak self] in self?.toggleArtworkBookmark(id: item.id) },
                onPrivateBookmark: { [weak self] in self?.toggleArtworkBookmark(id: item.id, forcePrivate: true, showPrivateTip: true) }
            )
            return cell

        case .none:
            return UICollectionViewCell()
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard collectionView === illustCollectionView,
              IllustSection(rawValue: indexPath.section) == .artworks,
              artworks.indices.contains(indexPath.item),
              presentedViewController == nil, !isBeingDismissed, transitionCoordinator == nil else { return }
        let pager = ArtworkPagerViewController(
            items: artworks, initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode, zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let zoomOptions = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: zoomOptions) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activeIllustPager = pager
        present(pager, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard collectionView === illustCollectionView,
              !PixAPRuntime.shared.settings.longPressDirectDownload,
              IllustSection(rawValue: indexPath.section) == .artworks,
              artworks.indices.contains(indexPath.item) else { return nil }
        let item = artworks[indexPath.item]
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onBookmark: { [weak self] isPrivate in
                self?.toggleArtworkBookmark(id: item.id, forcePrivate: isPrivate ? true : nil, showPrivateTip: isPrivate)
            },
            onMuteWork: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteWork(id: item.id)
                    guard let self else { return }
                    self.artworks.removeAll { $0.id == item.id }
                    self.waterfallLayout.invalidateLayout()
                    self.illustCollectionView.reloadData()
                    self.activeIllustPager?.updateItems(self.artworks)
                    self.updateEmptyState()
                }
            },
            onMuteAuthor: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                    guard let self else { return }
                    self.artworks.removeAll { $0.authorId == item.authorId }
                    self.waterfallLayout.invalidateLayout()
                    self.illustCollectionView.reloadData()
                    self.activeIllustPager?.updateItems(self.artworks)
                    self.updateEmptyState()
                }
            }
        )
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if collectionView === watchlistCollectionView {
            let visible = displayedWatchlistRows
            if visible.indices.contains(indexPath.item) {
                loadWatchlistEpisodesIfNeeded(for: visible[indexPath.item].key)
            }
            if indexPath.item >= max(0, visible.count - 3) {
                fetchWatchlist(reset: false)
            }
            return
        }
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        if IllustSection(rawValue: indexPath.section) == .artworks,
           indexPath.item >= max(0, artworks.count - 6) {
            fetchIllustFeed(reset: false)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    private func toggleWatchlistArtworkBookmark(id: Int, forcePrivate: Bool? = nil, showPrivateTip: Bool = false) {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self else { return }
            var foundRowIdx: Int?
            var foundEpIdx: Int?
            var targetSeriesId: Int?
            for (rIdx, row) in self.watchlistRows.enumerated() {
                if case .manga(let series, let eps, _) = row, let eIdx = eps.firstIndex(where: { $0.id == id }) {
                    foundRowIdx = rIdx; foundEpIdx = eIdx; targetSeriesId = series.id; break
                }
            }
            guard let rIdx = foundRowIdx, let eIdx = foundEpIdx, let seriesId = targetSeriesId,
                  case .manga(let series, var eps, let loading) = self.watchlistRows[rIdx] else { return }
            let old = eps[eIdx]
            let next = forcePrivate == true ? true : !old.isBookmarked
            let ticket = self.bookmarkSync.beginLocalRequest(id: id, baseline: old.isBookmarked)
            eps[eIdx] = old.withBookmarked(next)
            self.watchlistRows[rIdx] = .manga(series, episodes: eps, loading: loading)
            self.reloadDisplayedWatchlistRow(forKey: "m_\(series.id)")
            self.activeWatchlistPager?.updateItems(eps)
            PixAPHaptics.impact(.light)
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id, currentlyBookmarked: old.isBookmarked, forcePrivate: forcePrivate, expectedScope: scope
            )
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(scope) else { return }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            if confirmed == true, showPrivateTip, forcePrivate == true {
                PrivateBookmarkFeedback.showPrivateBookmarkedTip()
            } else if decision.shouldApply {
                // P0-01: Re-locate row by stable seriesId & artwork id — never index by stale pre-await rIdx!
                if let liveRowIdx = self.watchlistRows.firstIndex(where: {
                    if case .manga(let s, _, _) = $0 { return s.id == seriesId }
                    return false
                }), case .manga(let liveSeries, var liveEps, let liveLoading) = self.watchlistRows[liveRowIdx],
                   let liveEpIdx = liveEps.firstIndex(where: { $0.id == id }) {
                    liveEps[liveEpIdx] = liveEps[liveEpIdx].withBookmarked(decision.targetState)
                    self.watchlistRows[liveRowIdx] = .manga(liveSeries, episodes: liveEps, loading: liveLoading)
                    self.reloadDisplayedWatchlistRow(forKey: "m_\(liveSeries.id)")
                    self.activeWatchlistPager?.updateItems(liveEps)
                }
                if decision.showError {
                    let lang = PixAPRuntime.shared.settings.language
                    NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
                }
            }
        }
    }

    // MARK: - WaterfallLayoutDelegate & Watchlist Flow Sizing

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        switch IllustSection(rawValue: indexPath.section) {
        case .avatarStrip:
            // Avatar strip (84pt full-bleed) + 10pt top gap + 44pt filter bar + 2pt (plus 8pt inter-section = 10pt bottom gap)
            return FeedArtistAvatarStripView.preferredHeight + 56
        case .artworks:
            guard artworks.indices.contains(indexPath.item) else { return width * 1.25 }
            return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
        case .none:
            return 1
        }
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        switch IllustSection(rawValue: section) {
        case .avatarStrip: return 1
        case .artworks: return max(1, config.columns)
        case .none: return 1
        }
    }

    func waterfallLayout(_ layout: WaterfallLayout, spansFullWidthInSection section: Int) -> Bool {
        IllustSection(rawValue: section) == .avatarStrip
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window else { return nil }
        if selectedTab == .subscriptions {
            return subscriptionFeedController.sourceImageView(forArtworkID: id)
        }
        if selectedTab == .watchlist {
            for cell in watchlistCollectionView.visibleCells {
                if let shelf = cell as? InfuseHorizontalShelfCollectionCell,
                   let v = PixAPZoomTransitionValidator.validSourceView(
                       shelf.shelfView.sourceImageView(forArtworkID: id),
                       in: win
                   ) {
                    return v
                }
            }
            return nil
        }
        guard let idx = artworks.firstIndex(where: { $0.id == id }),
              let cell = illustCollectionView.cellForItem(
                  at: IndexPath(item: idx, section: IllustSection.artworks.rawValue)
              ) as? ArtworkGridCell else { return nil }
        return PixAPZoomTransitionValidator.validSourceView(cell.transitionImageView, in: win)
    }

    func sourceNovelView(forNovelID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window else { return nil }
        for cell in watchlistCollectionView.visibleCells {
            if let shelf = cell as? InfuseHorizontalShelfCollectionCell,
               let v = PixAPZoomTransitionValidator.validSourceView(
                   shelf.shelfView.sourceNovelView(forNovelID: id), in: win
               ) {
                return v
            }
        }
        return nil
    }

    func requestMoreArtworksForPager() {
        if selectedTab == .illustManga { fetchIllustFeed(reset: false) }
    }

    #if targetEnvironment(simulator)
    func selectSubscriptionsTabForDemo() {
        guard let idx = availableTabs.firstIndex(of: .subscriptions) else { return }
        selectedTab = .subscriptions
        topTabBar.setSelectedIndex(idx, animated: false)
        updateVisibleCanvas()
        subscriptionFeedController.refreshFromParent(force: false)
    }
    #endif
}

extension UnifiedFeedViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let isWide = collectionView.bounds.width >= 600
        let tileH = (isWide ? PixAPLayoutTokens.shelfTileSizeWide : PixAPLayoutTokens.shelfTileSizePhone).height
        return CGSize(width: max(200, collectionView.bounds.width), height: InfuseHorizontalShelfCollectionCell.preferredHeight(tileHeight: tileH, hasAvatar: true))
    }
}
