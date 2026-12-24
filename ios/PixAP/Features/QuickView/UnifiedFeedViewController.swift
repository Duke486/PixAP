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
        /// Grid spacing by container width (>= 600), same predicate as the artwork waterfall.
        @Published var gridSpacing: CGFloat = PixAPLayoutTokens.gridSpacingPhone
        @Published var isWideLayout: Bool = false
        @Published var scrollToTopToken: Int = 0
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

    let loadingIndicator = UIActivityIndicatorView(style: .medium)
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
    var isFetchingNovel = false
    var isFetchingWatchlist = false
    var illustFetchGen = 0
    var novelFetchGen = 0
    var watchlistFetchGen = 0
    var illustFetchTask: Task<Void, Never>?
    var novelFetchTask: Task<Void, Never>?
    var watchlistFetchTask: Task<Void, Never>?
    var bookmarkSync = FeedBookmarkSyncTracker()
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?
    private var lastSyncedBoundsSize: CGSize = .zero
    var pendingRefetch = false
    weak var activePager: ArtworkPagerViewController?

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
                return PrimaryTab(rawValue: self.selectedTab.rawValue + delta) != nil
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
            onTapAuthor: { [weak self] novel in self?.openAuthor(user: novel.user) },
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

    private func buildStatusAndGuestViews() {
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
        topTabBar.configure(
            titles: [
                PixAPL10n.text("tab_illust_manga", language: lang, fallback: "插画·漫画"),
                PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说"),
                PixAPL10n.text("tab_watchlist", language: lang, fallback: "追更"),
            ],
            selectedIndex: selectedTab.rawValue,
            language: lang
        )
        syncFilterControlForActiveTab()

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
        }
    }

    private func activeCanvasView() -> UIView? {
        switch selectedTab {
        case .illustManga: return illustCollectionView
        case .novel: return novelHostController?.view
        case .watchlist: return watchlistCollectionView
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
        novelHostController?.view.isHidden = !showFeed || selectedTab != .novel
        watchlistCollectionView.isHidden = !showFeed || selectedTab != .watchlist
        filterBarContainer.isHidden = !showFeed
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
