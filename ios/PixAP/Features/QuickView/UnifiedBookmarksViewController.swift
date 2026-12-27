import PixAPCore
import SwiftUI
import UIKit

/// 3.0 Me → 收藏 (Bookmarks) controller strictly following Structure 1:
/// - Top `ProgressiveBlurTopTabBar`: `插画·漫画 | 小说 | 追更`
/// - `插画·漫画`: `公开 | 私密` `LiquidGlassSegmentedControl` + optional local tag filter strip
///   (only visible when `bookmarkTagFilterEnabled` is ON, powered by `LocalBookmarkTagIndexStore`),
///   plus full `WaterfallLayout` & `.zoom` 一镜到底.
/// - `小说`: `公开 | 私密 | 书签` (`NovelCardRowView` + `NovelReaderViewController`, full pagination & retry).
/// - `追更`: compact small-card list (`全部 | 漫画系列 | 小说系列`, independent cursors & retry).
// 用户决策：3.0 收藏页严格采用结构 1（插画·漫画 / 小说 / 追更）；小说含「公开 / 私密 / 书签」；追更以紧凑小卡形式展示；取消旧「收藏标签」，改为开启「使用标签筛选收藏」后按本机静默索引标签筛选。
final class UnifiedBookmarksViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    enum PrimaryTab: Int, CaseIterable {
        case illustManga = 0
        case novel = 1
        case watchlist = 2
    }

    @MainActor
    final class BookmarksSwiftUIModel: ObservableObject {
        @Published var novels: [PixivNovel] = []
        @Published var markedNovels: [PixivMarkedNovel] = []
        @Published var isNovelMarkersMode = false
        @Published var isLoadingNovels = false
        @Published var hasMoreNovels = false
        @Published var hasActiveNovelTagFilter = false
        @Published var novelErrorMessage: String?

        @Published var mangaSeries: [PixivWatchlistMangaSeries] = []
        @Published var novelSeries: [PixivNovelWatchlistItem] = []
        @Published var watchlistFilter = 0 // 0=全部, 1=漫画系列, 2=小说系列
        @Published var isLoadingMangaWatchlist = false
        @Published var isLoadingNovelWatchlist = false
        @Published var hasMoreMangaWatchlist = false
        @Published var hasMoreNovelWatchlist = false
        @Published var mangaWatchlistError: String?
        @Published var novelWatchlistError: String?
        @Published var isWideLayout: Bool = false
        @Published var isWatchlistWideLayout: Bool = false
        @Published var horizontalLeadingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var horizontalTrailingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var gridSpacing: CGFloat = PixAPLayoutTokens.gridSpacingPhone
        @Published var revision: Int = 0

        var isLoadingAnyWatchlist: Bool {
            isLoadingMangaWatchlist || isLoadingNovelWatchlist
        }
    }

    struct IllustBookmarkBucket {
        var items: [ArtworkCardItem] = []
        var nextURL: String?
        var isLoading = false
        var hasLoadedOnce = false
        var errorMessage: String?
        var generation: UInt64 = 0
        var task: Task<Void, Never>?
        var batchIndexTask: Task<Void, Never>?
    }

    struct NovelListBucket {
        var items: [PixivNovel] = []
        var nextURL: String?
        var isLoading = false
        var hasLoadedOnce = false
        var errorMessage: String?
        var generation: UInt64 = 0
        var task: Task<Void, Never>?
        var batchIndexTask: Task<Void, Never>?
    }

    struct NovelMarkersBucket {
        var items: [PixivMarkedNovel] = []
        var nextURL: String?
        var isLoading = false
        var hasLoadedOnce = false
        var errorMessage: String?
        var generation: UInt64 = 0
        var task: Task<Void, Never>?
    }

    struct WatchlistMangaBucket {
        var items: [PixivWatchlistMangaSeries] = []
        var nextURL: String?
        var isLoading = false
        var hasLoadedOnce = false
        var errorMessage: String?
        var generation: UInt64 = 0
        var task: Task<Void, Never>?
    }

    struct WatchlistNovelBucket {
        var items: [PixivNovelWatchlistItem] = []
        var nextURL: String?
        var isLoading = false
        var hasLoadedOnce = false
        var errorMessage: String?
        var generation: UInt64 = 0
        var task: Task<Void, Never>?
    }

    static let maxTagFilterAutoFillPages = 5

    let topTabBar = ProgressiveBlurTopTabBar()
    // 用户决策：全项目悬浮分段切换器统一采用单层真液态玻璃 LiquidGlassSegmentedControl；
    // 收藏页标签筛选改为「公开 / 私密」右侧的悬浮筛选按钮，点击弹窗多选标签（含作品数量）。
    let subBarStack = UIStackView()
    let subControl = LiquidGlassSegmentedControl()
    let tagFilterButton = UIButton(type: .system)

    let waterfall = WaterfallLayout()
    lazy var illustCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)
    let refreshControl = UIRefreshControl()
    var prefetcher: ArtworkFeedPrefetcher?
    let loadingIndicator = UIActivityIndicatorView(style: .medium)
    let emptyLabel = UILabel()
    let continueTagSearchButton = UIButton(type: .system)
    let errorStateView = NativeErrorStateView()

    let swiftUIModel = BookmarksSwiftUIModel()
    var novelHost: UIHostingController<UnifiedBookmarksNovelView>?
    var watchlistHost: UIHostingController<UnifiedBookmarksWatchlistGridView>?

    var selectedTab: PrimaryTab = .illustManga
    var illustRestrict = 0 // 0=public, 1=private
    var novelSubTab = 0 // 0=public, 1=private, 2=markers
    var selectedIllustTagsJP: Set<String> = []
    var excludedIllustTagsJP: Set<String> = []
    var selectedNovelTagsJP: Set<String> = []
    var excludedNovelTagsJP: Set<String> = []
    var illustTagMatchAll = false
    var novelTagMatchAll = false
    var allIndexedTags: [IndexedBookmarkTag] = []
    var allIndexedWorkTagSets: [Int: Set<String>] = [:]
    var illustTagFilterAutoFillPagesRemaining = 0
    var novelTagFilterAutoFillPagesRemaining = 0

    // Per-bucket isolated state (prevents cross-tab/cross-restrict data bleed & wedged pagination)
    var illustBuckets: [Int: IllustBookmarkBucket] = [0: IllustBookmarkBucket(), 1: IllustBookmarkBucket()]
    var novelBuckets: [Int: NovelListBucket] = [0: NovelListBucket(), 1: NovelListBucket()]
    var novelMarkersBucket = NovelMarkersBucket()
    var watchlistMangaBucket = WatchlistMangaBucket()
    var watchlistNovelBucket = WatchlistNovelBucket()

    var displayedArtworks: [ArtworkCardItem] = []
    var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    var bookmarkSync = FeedBookmarkSyncTracker()
    var bookmarkMutationVersion: UInt64 = 0
    var unbookmarkedWorkVersions: [Int: UInt64] = [:]
    var unbookmarkedNovelVersions: [Int: UInt64] = [:]
    var lastSyncedBoundsSize: CGSize = .zero
    var lastIllustScrollY: CGFloat = 0
    var lastSwiftUIScrollY: CGFloat = 0
    var isFloatingSubBarHidden = false
    var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?
    private let backButton = UIButton(type: .system)
    weak var activePager: ArtworkPagerViewController?

    init() { super.init(nibName: nil, bundle: nil) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit {
        NotificationCenter.default.removeObserver(self)
        cancelAllBucketTasks()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        config = liveDisplayConfig()

        buildIllustCollectionView()
        buildNovelAndWatchlistHosts()
        buildStatusViews()
        buildTopBars()
        refreshChrome()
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
            contentViewProvider: { [weak self] in
                guard let self else { return nil }
                switch self.selectedTab {
                case .illustManga: return self.illustCollectionView
                case .novel: return self.novelHost?.view
                case .watchlist: return self.watchlistHost?.view
                }
            },
            companionViewsProvider: { [weak self] in
                guard let self else { return [] }
                return [self.subBarStack]
            },
            snapshotClipMinYProvider: { [weak self] in
                guard let self else { return 0 }
                let safeTop = min(self.view.safeAreaInsets.top, self.view.window?.safeAreaInsets.top ?? self.view.safeAreaInsets.top)
                return safeTop + ProgressiveBlurTopTabBar.barContentHeight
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
        nc.addObserver(self, selector: #selector(handleSettingsChanged(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleMuteChanged(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleAccountChanged(_:)), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationCacheDidClear, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleBookmarkChanged(_:)))
        nc.addObserver(self, selector: #selector(handleNovelBookmarkChanged(_:)), name: .pixapNovelBookmarkDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleBookmarkTagIndexChanged(_:)), name: .pixapBookmarkTagIndexDidChange, object: nil)

        reloadLocalTagStrip()
        restoreIllustDiskSnapshotIfAvailable(for: illustRestrict)
        applyLocalTagFilter()
        fetchIllustBookmarks(for: illustRestrict, reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.enableSystemEdgeSwipeBack()
        updateBackButtonVisibility()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        prefetcher?.cancelAll()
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
            if live.columns != waterfall.defaultColumns
                || live.columns != config.columns
                || live.pureImageMode != config.pureImageMode
                || live.showAIBadge != config.showAIBadge {
                config = live
                waterfall.defaultColumns = max(1, live.columns)
                waterfall.invalidateLayout()
            }
            if UIDevice.current.isPadOrMac(for: size), isFloatingSubBarHidden {
                setFloatingSubBarHidden(false, animated: false)
            }
        }
        applyInsets()
    }

    // MARK: - Build Views

    private func buildIllustCollectionView() {
        waterfall.delegate = self
        waterfall.defaultColumns = max(1, config.columns)
        illustCollectionView.backgroundColor = .clear
        illustCollectionView.alwaysBounceVertical = true
        illustCollectionView.contentInsetAdjustmentBehavior = .never
        illustCollectionView.dataSource = self
        illustCollectionView.delegate = self
        let pf = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] ip in
                guard let self, self.displayedArtworks.indices.contains(ip.item) else { return nil }
                return self.displayedArtworks[ip.item]
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        prefetcher = pf
        illustCollectionView.prefetchDataSource = pf
        illustCollectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        illustCollectionView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        illustCollectionView.refreshControl = refreshControl
        view.addSubview(illustCollectionView)

        NSLayoutConstraint.activate([
            illustCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            illustCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            illustCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            illustCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildNovelAndWatchlistHosts() {
        let novelHC = UIHostingController(rootView: UnifiedBookmarksNovelView(
            model: swiftUIModel,
            onTapNovel: { [weak self] novel in self?.openNovel(novelId: novel.id, preloaded: novel) },
            onTapMarker: { [weak self] marked in self?.openNovel(novelId: marked.novel.id, preloaded: marked.novel) },
            onTapAuthor: { [weak self] user in self?.openAuthor(user: user) },
            onTapSeries: { [weak self] sid in self?.openNovelSeries(sid) },
            onToggleBookmark: { [weak self] novel, isPrivate in self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate) },
            onLoadMore: { [weak self] in
                guard let self else { return }
                self.fetchNovelBookmarks(for: self.novelSubTab, reset: false)
            },
            onContinueTagSearch: { [weak self] in
                self?.continueNovelTagSearch()
            },
            onRetry: { [weak self] in
                guard let self else { return }
                self.fetchNovelBookmarks(for: self.novelSubTab, reset: true)
            },
            onRefresh: { [weak self] in
                await self?.refreshNovelTabAsync()
            },
            onScrollOffsetChanged: { [weak self] y in
                self?.handleSwiftUIScroll(normalizedY: y)
            }
        ))
        novelHC.view.backgroundColor = .clear
        novelHC.view.translatesAutoresizingMaskIntoConstraints = false
        novelHC.view.isHidden = true
        addChild(novelHC)
        view.addSubview(novelHC.view)
        novelHC.didMove(toParent: self)
        novelHost = novelHC

        let watchHC = UIHostingController(rootView: UnifiedBookmarksWatchlistGridView(
            model: swiftUIModel,
            onTapMangaSeries: { [weak self] s in self?.openMangaSeries(seriesId: s.id, title: s.title) },
            onTapNovelSeries: { [weak self] s in self?.openNovelSeries(s.id) },
            onLoadMoreManga: { [weak self] in self?.fetchWatchlistManga(reset: false) },
            onLoadMoreNovel: { [weak self] in self?.fetchWatchlistNovel(reset: false) },
            onRetryManga: { [weak self] in self?.fetchWatchlistManga(reset: true) },
            onRetryNovel: { [weak self] in self?.fetchWatchlistNovel(reset: true) },
            onRefresh: { [weak self] in
                await self?.refreshWatchlistTabAsync()
            },
            onScrollOffsetChanged: { [weak self] y in
                self?.handleSwiftUIScroll(normalizedY: y)
            }
        ))
        watchHC.view.backgroundColor = .clear
        watchHC.view.translatesAutoresizingMaskIntoConstraints = false
        watchHC.view.isHidden = true
        addChild(watchHC)
        view.addSubview(watchHC.view)
        watchHC.didMove(toParent: self)
        watchlistHost = watchHC

        for v in [novelHC.view!, watchHC.view!] {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: view.topAnchor),
                v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }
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

        var continueCfg = UIButton.Configuration.tinted()
        continueCfg.cornerStyle = .capsule
        continueCfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        continueTagSearchButton.configuration = continueCfg
        continueTagSearchButton.isHidden = true
        continueTagSearchButton.translatesAutoresizingMaskIntoConstraints = false
        continueTagSearchButton.addTarget(self, action: #selector(handleContinueIllustTagSearch), for: .touchUpInside)
        view.addSubview(continueTagSearchButton)

        errorStateView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.topAnchor.constraint(equalTo: safe.topAnchor, constant: 120),
            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 28),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -28),
            continueTagSearchButton.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            continueTagSearchButton.topAnchor.constraint(equalTo: emptyLabel.bottomAnchor, constant: 12),
            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 96),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func buildTopBars() {
        topTabBar.translatesAutoresizingMaskIntoConstraints = false
        topTabBar.onSelectTab = { [weak self] idx in
            guard let self, let next = PrimaryTab(rawValue: idx) else { return }
            self.subTabSwipeCoordinator?.cancelActiveTransition()
            self.switchTab(to: next)
        }
        let lang = PixAPRuntime.shared.settings.language
        backButton.configurePixAPCircleGlass(
            symbol: "chevron.backward",
            label: PixAPL10n.text("back", language: lang, fallback: "返回")
        )
        backButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeAccessory).isActive = true
        backButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeAccessory).isActive = true
        backButton.addTarget(self, action: #selector(handleBackTap), for: .touchUpInside)
        topTabBar.setLeadingAccessory(backButton)
        updateBackButtonVisibility()
        view.addSubview(topTabBar)

        subControl.preferredControlHeight = PixAPLayoutTokens.segmentHeightPage
        subControl.horizontalItemPadding = 14
        subControl.translatesAutoresizingMaskIntoConstraints = false
        subControl.addTarget(self, action: #selector(handleSubControlChanged), for: .valueChanged)

        tagFilterButton.translatesAutoresizingMaskIntoConstraints = false
        tagFilterButton.addTarget(self, action: #selector(presentTagFilterSheet), for: .touchUpInside)
        tagFilterButton.isHidden = true

        subBarStack.axis = .horizontal
        subBarStack.alignment = .center
        subBarStack.spacing = 8
        subBarStack.translatesAutoresizingMaskIntoConstraints = false
        subBarStack.addArrangedSubview(subControl)
        subBarStack.addArrangedSubview(tagFilterButton)
        view.addSubview(subBarStack)

        let safeGuide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topTabBar.topAnchor.constraint(equalTo: view.topAnchor),
            topTabBar.leadingAnchor.constraint(equalTo: safeGuide.leadingAnchor),
            topTabBar.trailingAnchor.constraint(equalTo: safeGuide.trailingAnchor),

            subBarStack.topAnchor.constraint(
                equalTo: topTabBar.bottomAnchor,
                constant: -ProgressiveBlurTopTabBar.bottomFeatherExtension + 6
            ),
            subBarStack.centerXAnchor.constraint(equalTo: safeGuide.centerXAnchor),
            subBarStack.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),

            subControl.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),
            tagFilterButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),
            tagFilterButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])

        topTabBar.attach(to: illustCollectionView)
    }

    // MARK: - Chrome, Insets & Floating Bar Scroll Visibility

    private func updateBackButtonVisibility() {
        let canPop = (navigationController?.viewControllers.count ?? 0) > 1
        backButton.isHidden = !canPop
    }

    @objc private func handleBackTap() {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    func refreshChrome() {
        let lang = PixAPRuntime.shared.settings.language
        topTabBar.configure(
            titles: [
                PixAPL10n.text("tab_illust", language: lang, fallback: "插画"),
                PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说"),
                PixAPL10n.text("tab_watchlist", language: lang, fallback: "追更"),
            ],
            selectedIndex: selectedTab.rawValue,
            language: lang
        )
        switch selectedTab {
        case .illustManga:
            subControl.configure(
                titles: [
                    PixAPL10n.text("public", language: lang, fallback: "公开"),
                    PixAPL10n.text("filter_private", language: lang, fallback: "私密"),
                ],
                selectedIndex: illustRestrict
            )
        case .novel:
            subControl.configure(
                titles: [
                    PixAPL10n.text("public", language: lang, fallback: "公开"),
                    PixAPL10n.text("filter_private", language: lang, fallback: "私密"),
                    PixAPL10n.text("bookmark_novel_markers", language: lang, fallback: "书签"),
                ],
                selectedIndex: novelSubTab
            )
        case .watchlist:
            subControl.configure(
                titles: [
                    PixAPL10n.text("all", language: lang, fallback: "全部"),
                    PixAPL10n.text("home_tab_manga", language: lang, fallback: "漫画"),
                    PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说"),
                ],
                selectedIndex: swiftUIModel.watchlistFilter
            )
        }
    }

    func updateVisibleCanvas() {
        illustCollectionView.isHidden = selectedTab != .illustManga
        novelHost?.view.isHidden = selectedTab != .novel
        watchlistHost?.view.isHidden = selectedTab != .watchlist
        if selectedTab == .illustManga {
            topTabBar.attach(to: illustCollectionView)
        } else {
            prefetcher?.cancelAll()
            errorStateView.hide()
            loadingIndicator.stopAnimating()
            emptyLabel.isHidden = true
            continueTagSearchButton.isHidden = true
            setFloatingSubBarHidden(false, animated: true)
        }
    }

    func applyInsets() {
        guard isViewLoaded, transitionCoordinator == nil, presentedViewController == nil else { return }
        let safe = view.safeAreaInsets
        let windowTopSafe = view.window?.safeAreaInsets.top ?? safe.top
        // Align top tabs with the navigation bar row on iPhone push instead of stacking below a 44pt gap.
        let effectiveTopSafe = min(safe.top, windowTopSafe > 0 ? windowTopSafe : safe.top)
        topTabBar.updateTopSafeAreaInset(effectiveTopSafe)
        let topPad = effectiveTopSafe + ProgressiveBlurTopTabBar.barContentHeight + 48
        let insets = UIEdgeInsets(top: topPad, left: 0, bottom: safe.bottom + 12, right: 0)
        if illustCollectionView.contentInset != insets {
            illustCollectionView.contentInset = insets
            illustCollectionView.verticalScrollIndicatorInsets = insets
        }
        let navBarExtra = max(0, safe.top - effectiveTopSafe)
        let swiftUINovelTop = max(0, ProgressiveBlurTopTabBar.barContentHeight + 46 - navBarExtra)
        let swiftUIWatchTop = max(0, ProgressiveBlurTopTabBar.barContentHeight + 46 - navBarExtra)
        novelHost?.additionalSafeAreaInsets = UIEdgeInsets(top: swiftUINovelTop, left: 0, bottom: 0, right: 0)
        watchlistHost?.additionalSafeAreaInsets = UIEdgeInsets(top: swiftUIWatchTop, left: 0, bottom: 0, right: 0)
        let wide = view.bounds.width >= 680
        if swiftUIModel.isWideLayout != wide {
            swiftUIModel.isWideLayout = wide
        }
        let watchWide = view.bounds.width >= 620
        if swiftUIModel.isWatchlistWideLayout != watchWide {
            swiftUIModel.isWatchlistWideLayout = watchWide
        }

        let pad = UIDevice.current.isPadOrMac(for: view.bounds.size)
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: pad)
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        let additional = additionalSafeAreaInsets
        let effectiveLeft = max(max(0, safe.left - additional.left), additional.left)
        let systemRight = max(0, safe.right - additional.right)
        let sec = UIEdgeInsets(top: 6, left: side + effectiveLeft, bottom: 12, right: side + systemRight)
        if abs(swiftUIModel.horizontalLeadingInset - side) > 0.5 { swiftUIModel.horizontalLeadingInset = side }
        if abs(swiftUIModel.horizontalTrailingInset - side) > 0.5 { swiftUIModel.horizontalTrailingInset = side }
        if abs(swiftUIModel.gridSpacing - spacing) > 0.5 { swiftUIModel.gridSpacing = spacing }
        if waterfall.sectionInsets != sec || waterfall.columnSpacing != spacing || waterfall.rowSpacing != spacing {
            waterfall.columnSpacing = spacing
            waterfall.rowSpacing = spacing
            waterfall.sectionInsets = sec
            waterfall.invalidateLayout()
        }
    }

    func setFloatingSubBarHidden(_ hidden: Bool, animated: Bool) {
        // 用户决策：所有带公开/私密筛选条的分页在 iPhone 上滑隐藏、下滑/顶部浮现，iPad/Mac 常显。
        let effectiveHidden = UIDevice.current.isPadOrMac(for: view.bounds.size) ? false : hidden
        guard effectiveHidden != isFloatingSubBarHidden else { return }
        isFloatingSubBarHidden = effectiveHidden
        let apply = {
            let alpha: CGFloat = effectiveHidden ? 0 : 1
            let tx: CGAffineTransform = effectiveHidden ? CGAffineTransform(translationX: 0, y: -22) : .identity
            self.subBarStack.alpha = alpha
            self.subBarStack.transform = tx
        }
        if animated {
            UIView.animate(springDuration: 0.30, bounce: 0.08, animations: apply)
        } else {
            apply()
        }
    }

    func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    func handleSwiftUIScroll(normalizedY: CGFloat) {
        guard !UIDevice.current.isPadOrMac(for: view.bounds.size) else {
            if isFloatingSubBarHidden { setFloatingSubBarHidden(false, animated: false) }
            return
        }
        let clampedY = max(0, normalizedY)
        let delta = clampedY - lastSwiftUIScrollY
        lastSwiftUIScrollY = clampedY
        if clampedY <= 18 {
            setFloatingSubBarHidden(false, animated: true)
        } else if delta > 14 {
            setFloatingSubBarHidden(true, animated: true)
        } else if delta < -10 {
            setFloatingSubBarHidden(false, animated: true)
        }
    }

    @MainActor
    func refreshNovelTabAsync() async {
        fetchNovelBookmarks(for: novelSubTab, reset: true)
        if novelSubTab == 2 {
            await novelMarkersBucket.task?.value
        } else {
            await novelBuckets[novelSubTab]?.task?.value
        }
    }

    @MainActor
    func refreshWatchlistTabAsync() async {
        let filter = swiftUIModel.watchlistFilter
        if filter == 0 || filter == 1 {
            fetchWatchlistManga(reset: true)
        }
        if filter == 0 || filter == 2 {
            fetchWatchlistNovel(reset: true)
        }
        if filter == 0 || filter == 1 {
            await watchlistMangaBucket.task?.value
        }
        if filter == 0 || filter == 2 {
            await watchlistNovelBucket.task?.value
        }
    }

    // MARK: - Scroll Direction Auto-Hide (iPhone) & CollectionView Delegates

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === illustCollectionView else { return }
        guard !UIDevice.current.isPadOrMac(for: view.bounds.size) else {
            if isFloatingSubBarHidden { setFloatingSubBarHidden(false, animated: false) }
            return
        }
        let minY = -scrollView.contentInset.top
        let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom)
        let y = scrollView.contentOffset.y
        let scrollableRange = maxY - minY
        guard scrollableRange >= 48, y >= minY && y <= maxY else {
            lastIllustScrollY = min(max(y, minY), maxY)
            if y <= minY + 12 || scrollableRange < 48 {
                setFloatingSubBarHidden(false, animated: true)
            }
            return
        }
        let delta = y - lastIllustScrollY
        lastIllustScrollY = y
        if y <= minY + 18 {
            setFloatingSubBarHidden(false, animated: true)
        } else if delta > 14 {
            setFloatingSubBarHidden(true, animated: true)
        } else if delta < -10 {
            setFloatingSubBarHidden(false, animated: true)
        }
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        displayedArtworks.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let item = displayedArtworks[indexPath.item]
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ArtworkGridCell.reuseIdentifier, for: indexPath) as! ArtworkGridCell
        let expectedScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        cell.configure(with: item, config: config, onToggleBookmark: {
            Task {
                _ = await NativeCoreService.shared.toggleArtworkBookmark(
                    id: item.id, currentlyBookmarked: item.isBookmarked, expectedScope: expectedScope
                )
            }
        })
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard displayedArtworks.indices.contains(indexPath.item),
              presentedViewController == nil, !isBeingDismissed, transitionCoordinator == nil else { return }
        let pager = ArtworkPagerViewController(
            items: displayedArtworks, initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode, zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let zoomOptions = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: zoomOptions) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        if indexPath.item >= max(0, displayedArtworks.count - 6) {
            fetchIllustBookmarks(for: illustRestrict, reset: false)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    @objc private func handleTranslationChanged() {
        guard isViewLoaded else { return }
        swiftUIModel.revision &+= 1
        illustCollectionView.reloadData()
    }

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard displayedArtworks.indices.contains(indexPath.item) else { return width * 1.25 }
        return ArtworkGridCell.preferredHeight(for: displayedArtworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        max(1, config.columns)
    }

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window else { return nil }
        guard let idx = displayedArtworks.firstIndex(where: { $0.id == id }),
              let cell = illustCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell else {
            return nil
        }
        return PixAPZoomTransitionValidator.validSourceView(cell.transitionImageView, in: win)
    }

    func requestMoreArtworksForPager() {
        fetchIllustBookmarks(for: illustRestrict, reset: false)
    }
}


// MARK: - UnifiedBookmarksViewController Data, Per-Bucket State Machine & Local Tag Filter

extension UnifiedBookmarksViewController {
    // MARK: - Cold-Start Disk Snapshot Hydration (P1-06)

    private struct BookmarkIllustDiskSnapshot: Codable, Sendable, FeedSnapshotFilterable {
        var artworks: [ArtworkCardItem]

        mutating func reapplyLiveContentFilter(allowAI: Bool) {
            artworks = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: allowAI)
        }
    }

    private func illustBookmarkSnapshotSlot(for restrictIndex: Int) -> String {
        restrictIndex == 1 ? "v3_bookmarks_illust_private" : "v3_bookmarks_illust_public"
    }

    func restoreIllustDiskSnapshotIfAvailable(for restrictIndex: Int) {
        var bucket = illustBuckets[restrictIndex] ?? IllustBookmarkBucket()
        guard bucket.items.isEmpty else { return }
        if let snap = NativeFeedDiskCache.load(
            BookmarkIllustDiskSnapshot.self,
            slot: illustBookmarkSnapshotSlot(for: restrictIndex),
            reapplyContentFilter: true,
            allowAI: true
        ), !snap.artworks.isEmpty {
            bucket.items = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: snap.artworks)
            illustBuckets[restrictIndex] = bucket
        }
    }

    func cancelAllBucketTasks() {
        for key in illustBuckets.keys {
            illustBuckets[key]?.task?.cancel()
            illustBuckets[key]?.task = nil
            illustBuckets[key]?.batchIndexTask?.cancel()
            illustBuckets[key]?.batchIndexTask = nil
            illustBuckets[key]?.generation &+= 1
            illustBuckets[key]?.isLoading = false
        }
        for key in novelBuckets.keys {
            novelBuckets[key]?.task?.cancel()
            novelBuckets[key]?.task = nil
            novelBuckets[key]?.batchIndexTask?.cancel()
            novelBuckets[key]?.batchIndexTask = nil
            novelBuckets[key]?.generation &+= 1
            novelBuckets[key]?.isLoading = false
        }
        novelMarkersBucket.task?.cancel()
        novelMarkersBucket.task = nil
        novelMarkersBucket.generation &+= 1
        novelMarkersBucket.isLoading = false

        watchlistMangaBucket.task?.cancel()
        watchlistMangaBucket.task = nil
        watchlistMangaBucket.generation &+= 1
        watchlistMangaBucket.isLoading = false

        watchlistNovelBucket.task?.cancel()
        watchlistNovelBucket.task = nil
        watchlistNovelBucket.generation &+= 1
        watchlistNovelBucket.isLoading = false
    }

    func activeIllustBucket() -> IllustBookmarkBucket {
        illustBuckets[illustRestrict] ?? IllustBookmarkBucket()
    }

    func isScopeStillCurrent(
        runtime rt: PixAPRuntime,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) -> Bool {
        guard rt === PixAPRuntime.shared else { return false }
        let live = rt.auth.activeScopeSnapshot
        return live.matchesActiveSession(expectedScope) && rt.isDemoMode == expectedScope.isDemoMode
    }

    // MARK: - Local Bookmark Tag Filter Button & Multi-Select Sheet (Illust·Manga & Novel)

    private var activeTagFilterMediaType: BookmarkIndexMediaType? {
        switch selectedTab {
        case .illustManga: return .illustManga
        case .novel: return novelSubTab == 2 ? nil : .novel
        case .watchlist: return nil
        }
    }

    private var currentSelectedTagsJP: Set<String> {
        get {
            switch selectedTab {
            case .illustManga: return selectedIllustTagsJP
            case .novel: return selectedNovelTagsJP
            case .watchlist: return []
            }
        }
        set {
            switch selectedTab {
            case .illustManga: selectedIllustTagsJP = newValue
            case .novel: selectedNovelTagsJP = newValue
            case .watchlist: break
            }
        }
    }

    private var currentExcludedTagsJP: Set<String> {
        get {
            switch selectedTab {
            case .illustManga: return excludedIllustTagsJP
            case .novel: return excludedNovelTagsJP
            case .watchlist: return []
            }
        }
        set {
            switch selectedTab {
            case .illustManga: excludedIllustTagsJP = newValue
            case .novel: excludedNovelTagsJP = newValue
            case .watchlist: break
            }
        }
    }

    private var currentTagMatchAll: Bool {
        get { selectedTab == .novel ? novelTagMatchAll : illustTagMatchAll }
        set {
            if selectedTab == .novel {
                novelTagMatchAll = newValue
            } else if selectedTab == .illustManga {
                illustTagMatchAll = newValue
            }
        }
    }

    func reloadLocalTagStrip() {
        let enabled = PixAPRuntime.shared.settings.bookmarkTagFilterEnabled
        guard enabled, let mediaType = activeTagFilterMediaType else {
            tagFilterButton.isHidden = true
            if !enabled {
                selectedIllustTagsJP.removeAll()
                excludedIllustTagsJP.removeAll()
                selectedNovelTagsJP.removeAll()
                excludedNovelTagsJP.removeAll()
                illustTagFilterAutoFillPagesRemaining = 0
                novelTagFilterAutoFillPagesRemaining = 0
            }
            if selectedTab == .illustManga { applyLocalTagFilter() } else if selectedTab == .novel { syncActiveNovelBucketToModel() }
            applyInsets()
            return
        }
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let acctKey = NativeCoreService.bookmarkAccountKey(for: scope)
        let store = PixAPRuntime.shared.bookmarkTagIndexStore
        let tags = (try? store.indexedTags(accountKey: acctKey, mediaType: mediaType)) ?? []
        allIndexedTags = tags
        allIndexedWorkTagSets = (try? store.indexedWorkTagSets(accountKey: acctKey, mediaType: mediaType)) ?? [:]
        let reconciled = BookmarkTagFilterEngine.reconcile(
            allTags: tags,
            workTagSets: allIndexedWorkTagSets,
            included: currentSelectedTagsJP,
            excluded: currentExcludedTagsJP,
            matchAll: currentTagMatchAll
        )
        currentSelectedTagsJP = reconciled.includedTags
        currentExcludedTagsJP = reconciled.excludedTags
        tagFilterButton.isHidden = false
        updateTagFilterButtonAppearance()
        applyInsets()
    }

    private func updateTagFilterButtonAppearance() {
        let count = currentSelectedTagsJP.count + currentExcludedTagsJP.count
        let lang = PixAPRuntime.shared.settings.language
        let accent = view.tintColor ?? AppleThemeTokens.pixivBlue
        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        let symCfg = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        cfg.image = UIImage(systemName: "line.3.horizontal.decrease", withConfiguration: symCfg)
        if count > 0 {
            cfg.title = "\(count)"
            cfg.imagePadding = 4
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
            cfg.baseForegroundColor = accent
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
                return out
            }
        } else {
            cfg.title = nil
            cfg.contentInsets = .zero
            cfg.baseForegroundColor = .label
        }
        tagFilterButton.configuration = cfg
        tagFilterButton.accessibilityLabel = PixAPL10n.text(
            "bookmark_tag_filter_sheet_title", language: lang, fallback: "标签筛选"
        )
    }

    @objc func presentTagFilterSheet() {
        guard activeTagFilterMediaType != nil else { return }
        if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
        reloadLocalTagStrip()
        let sheet = UIHostingController(rootView: BookmarkTagFilterSheetView(
            tags: allIndexedTags,
            workTagSets: allIndexedWorkTagSets,
            initialIncluded: currentSelectedTagsJP,
            initialExcluded: currentExcludedTagsJP,
            initialMatchAll: currentTagMatchAll,
            onApply: { [weak self] included, excluded, matchAll in
                self?.applySelectedLocalTags(included: included, excluded: excluded, matchAll: matchAll)
            },
            onDismiss: { [weak self] in self?.dismiss(animated: true) }
        ))
        sheet.modalPresentationStyle = .pageSheet
        if let detents = sheet.sheetPresentationController {
            detents.detents = [.medium(), .large()]
            detents.prefersGrabberVisible = true
        }
        present(sheet, animated: true)
    }

    private func applySelectedLocalTags(included: Set<String>, excluded: Set<String>, matchAll: Bool) {
        currentSelectedTagsJP = included
        currentExcludedTagsJP = excluded
        currentTagMatchAll = matchAll
        let hasFilter = !included.isEmpty || !excluded.isEmpty
        updateTagFilterButtonAppearance()
        switch selectedTab {
        case .illustManga:
            illustTagFilterAutoFillPagesRemaining = hasFilter ? Self.maxTagFilterAutoFillPages : 0
            applyLocalTagFilter()
        case .novel:
            novelTagFilterAutoFillPagesRemaining = hasFilter ? Self.maxTagFilterAutoFillPages : 0
            syncActiveNovelBucketToModel()
        case .watchlist:
            break
        }
    }

    private func matchedIndexedWorkIDs(
        mediaType: BookmarkIndexMediaType,
        tagsJP: Set<String>
    ) -> [String: Set<Int>] {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let acctKey = NativeCoreService.bookmarkAccountKey(for: scope)
        var result: [String: Set<Int>] = [:]
        for tagJP in tagsJP {
            result[tagJP] = (try? PixAPRuntime.shared.bookmarkTagIndexStore.workIds(
                accountKey: acctKey, mediaType: mediaType, tagJP: tagJP
            )) ?? []
        }
        return result
    }

    func applyLocalTagFilter() {
        let bucket = activeIllustBucket()
        let hasFilter = !selectedIllustTagsJP.isEmpty || !excludedIllustTagsJP.isEmpty
        if hasFilter {
            let unionTags = selectedIllustTagsJP.union(excludedIllustTagsJP)
            let tagMap = matchedIndexedWorkIDs(mediaType: .illustManga, tagsJP: unionTags)
            displayedArtworks = bucket.items.filter { item in
                var workTags = Set(item.tags)
                for tagJP in unionTags where tagMap[tagJP]?.contains(item.id) == true {
                    workTags.insert(tagJP)
                }
                return BookmarkTagFilterEngine.matches(
                    workTags: workTags,
                    included: selectedIllustTagsJP,
                    excluded: excludedIllustTagsJP,
                    matchAll: illustTagMatchAll
                )
            }
        } else {
            displayedArtworks = bucket.items
        }
        waterfall.invalidateLayout()
        illustCollectionView.reloadData()
        activePager?.updateItems(displayedArtworks)
        syncIllustStatusViews()

        if hasFilter,
           displayedArtworks.count < 6,
           illustTagFilterAutoFillPagesRemaining > 0,
           !bucket.isLoading,
           let next = bucket.nextURL, !next.isEmpty {
            illustTagFilterAutoFillPagesRemaining -= 1
            fetchIllustBookmarks(for: illustRestrict, reset: false)
        }
    }

    @objc func handleContinueIllustTagSearch() {
        illustTagFilterAutoFillPagesRemaining = Self.maxTagFilterAutoFillPages
        fetchIllustBookmarks(for: illustRestrict, reset: false)
    }

    func continueNovelTagSearch() {
        novelTagFilterAutoFillPagesRemaining = Self.maxTagFilterAutoFillPages
        fetchNovelBookmarks(for: novelSubTab, reset: false)
    }

    func syncIllustStatusViews() {
        guard selectedTab == .illustManga else { return }
        let bucket = activeIllustBucket()
        if bucket.isLoading && displayedArtworks.isEmpty {
            loadingIndicator.startAnimating()
        } else {
            loadingIndicator.stopAnimating()
        }
        if !bucket.isLoading {
            refreshControl.endRefreshing()
        }
        if let err = bucket.errorMessage, bucket.items.isEmpty, !bucket.isLoading {
            emptyLabel.isHidden = true
            continueTagSearchButton.isHidden = true
            let restrict = illustRestrict
            errorStateView.show(message: err) { [weak self] in
                self?.fetchIllustBookmarks(for: restrict, reset: true)
            }
            return
        }
        errorStateView.hide()
        let lang = PixAPRuntime.shared.settings.language
        emptyLabel.text = PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵")
        emptyLabel.isHidden = !displayedArtworks.isEmpty || bucket.isLoading
        let canContinueTagSearch = (!selectedIllustTagsJP.isEmpty || !excludedIllustTagsJP.isEmpty)
            && displayedArtworks.isEmpty
            && !bucket.isLoading
            && (bucket.nextURL?.isEmpty == false)
        if canContinueTagSearch {
            var cfg = continueTagSearchButton.configuration ?? UIButton.Configuration.tinted()
            cfg.title = PixAPL10n.text("bookmark_tag_continue_search", language: lang, fallback: "继续查找更多匹配")
            continueTagSearchButton.configuration = cfg
        }
        continueTagSearchButton.isHidden = !canContinueTagSearch
    }

    // MARK: - Tab & Sub-Control Switching (Isolated Per-Bucket Snapshots)

    func switchTab(to tab: PrimaryTab) {
        guard tab != selectedTab else { return }
        selectedTab = tab
        lastSwiftUIScrollY = 0
        setFloatingSubBarHidden(false, animated: true)
        refreshChrome()
        updateVisibleCanvas()
        reloadLocalTagStrip()
        applyInsets()
        switch tab {
        case .illustManga:
            applyLocalTagFilter()
            let bucket = activeIllustBucket()
            if !bucket.hasLoadedOnce && !bucket.isLoading {
                fetchIllustBookmarks(for: illustRestrict, reset: true)
            }
        case .novel:
            syncActiveNovelBucketToModel()
            let needsLoad: Bool = novelSubTab == 2
                ? (!novelMarkersBucket.hasLoadedOnce && !novelMarkersBucket.isLoading)
                : (!(novelBuckets[novelSubTab]?.hasLoadedOnce ?? false) && !(novelBuckets[novelSubTab]?.isLoading ?? false))
            if needsLoad {
                fetchNovelBookmarks(for: novelSubTab, reset: true)
            }
        case .watchlist:
            syncWatchlistBucketsToModel()
            if !watchlistMangaBucket.hasLoadedOnce && !watchlistMangaBucket.isLoading {
                fetchWatchlistManga(reset: true)
            }
            if !watchlistNovelBucket.hasLoadedOnce && !watchlistNovelBucket.isLoading {
                fetchWatchlistNovel(reset: true)
            }
        }
    }

    @objc func handleRefresh() {
        switch selectedTab {
        case .illustManga:
            fetchIllustBookmarks(for: illustRestrict, reset: true)
        case .novel:
            fetchNovelBookmarks(for: novelSubTab, reset: true)
        case .watchlist:
            fetchWatchlistManga(reset: true)
            fetchWatchlistNovel(reset: true)
        }
    }

    @objc func handleSubControlChanged() {
        let idx = subControl.selectedSegmentIndex
        switch selectedTab {
        case .illustManga:
            guard idx != illustRestrict else { return }
            illustRestrict = idx
            setFloatingSubBarHidden(false, animated: true)
            restoreIllustDiskSnapshotIfAvailable(for: idx)
            applyLocalTagFilter()
            let bucket = activeIllustBucket()
            if !bucket.hasLoadedOnce && !bucket.isLoading {
                fetchIllustBookmarks(for: idx, reset: true)
            }
        case .novel:
            guard idx != novelSubTab else { return }
            novelSubTab = idx
            lastSwiftUIScrollY = 0
            setFloatingSubBarHidden(false, animated: true)
            reloadLocalTagStrip()
            syncActiveNovelBucketToModel()
            let needsLoad: Bool = idx == 2
                ? (!novelMarkersBucket.hasLoadedOnce && !novelMarkersBucket.isLoading)
                : (!(novelBuckets[idx]?.hasLoadedOnce ?? false) && !(novelBuckets[idx]?.isLoading ?? false))
            if needsLoad {
                fetchNovelBookmarks(for: idx, reset: true)
            }
        case .watchlist:
            lastSwiftUIScrollY = 0
            setFloatingSubBarHidden(false, animated: true)
            swiftUIModel.watchlistFilter = idx
        }
    }

    // MARK: - Notifications

    @objc func handleBookmarkTagIndexChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        reloadLocalTagStrip()
        switch selectedTab {
        case .illustManga:
            applyLocalTagFilter()
        case .novel:
            syncActiveNovelBucketToModel()
        case .watchlist:
            break
        }
    }

    @objc func handleSettingsChanged(_ note: Notification) {
        let cat = AppSettingsStore.changeCategory(from: note)
        if cat.contains(.language) {
            refreshChrome()
            swiftUIModel.revision &+= 1
        }
        if cat.requiresLayoutRefresh {
            let live = liveDisplayConfig()
            config = live
            waterfall.defaultColumns = max(1, live.columns)
            waterfall.invalidateLayout()
            illustCollectionView.reloadData()
        }
        reloadLocalTagStrip()
    }

    @objc func handleMuteChanged(_ note: Notification) {
        for key in illustBuckets.keys {
            if let existing = illustBuckets[key]?.items, !existing.isEmpty {
                illustBuckets[key]?.items = NativeFeedDiskCache.reapplyLiveContentFilter(to: existing, allowAI: true)
            }
        }
        if selectedTab == .illustManga {
            applyLocalTagFilter()
        }
    }

    @objc func handleAccountChanged(_ note: Notification) {
        cancelAllBucketTasks()
        illustBuckets = [0: IllustBookmarkBucket(), 1: IllustBookmarkBucket()]
        novelBuckets = [0: NovelListBucket(), 1: NovelListBucket()]
        novelMarkersBucket = NovelMarkersBucket()
        watchlistMangaBucket = WatchlistMangaBucket()
        watchlistNovelBucket = WatchlistNovelBucket()
        unbookmarkedWorkVersions.removeAll()
        unbookmarkedNovelVersions.removeAll()
        bookmarkMutationVersion &+= 1
        selectedIllustTagsJP.removeAll()
        excludedIllustTagsJP.removeAll()
        selectedNovelTagsJP.removeAll()
        excludedNovelTagsJP.removeAll()
        illustTagFilterAutoFillPagesRemaining = 0
        novelTagFilterAutoFillPagesRemaining = 0
        displayedArtworks = []
        reloadLocalTagStrip()
        applyLocalTagFilter()
        syncActiveNovelBucketToModel()
        syncWatchlistBucketsToModel()
        switch selectedTab {
        case .illustManga:
            fetchIllustBookmarks(for: illustRestrict, reset: true)
        case .novel:
            fetchNovelBookmarks(for: novelSubTab, reset: true)
        case .watchlist:
            fetchWatchlistManga(reset: true)
            fetchWatchlistNovel(reset: true)
        }
    }

    @objc func handleBookmarkChanged(_ note: Notification) {
        guard let event = bookmarkSync.acceptExternalEvent(from: note) else { return }
        bookmarkMutationVersion &+= 1
        let rt = PixAPRuntime.shared
        let scope = rt.auth.activeScopeSnapshot
        if !event.isBookmarked {
            unbookmarkedWorkVersions[event.illustId] = bookmarkMutationVersion
            NativeCoreService.shared.silentlyRemoveBookmarkIndex(
                workId: event.illustId, expectedScope: scope, runtime: rt
            )
            for key in illustBuckets.keys {
                illustBuckets[key]?.items.removeAll { $0.id == event.illustId }
            }
            applyLocalTagFilter()
            reloadLocalTagStrip()
        } else {
            unbookmarkedWorkVersions.removeValue(forKey: event.illustId)
        }
    }

    @objc func handleNovelBookmarkChanged(_ note: Notification) {
        guard let nid = note.userInfo?["novelId"] as? Int,
              let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
        bookmarkMutationVersion &+= 1
        let rt = PixAPRuntime.shared
        let scope = rt.auth.activeScopeSnapshot
        if !bookmarked {
            unbookmarkedNovelVersions[nid] = bookmarkMutationVersion
            NativeCoreService.shared.silentlyRemoveNovelBookmarkIndex(novelId: nid, expectedScope: scope, runtime: rt)
            for key in novelBuckets.keys {
                novelBuckets[key]?.items.removeAll { $0.id == nid }
            }
            if selectedTab == .novel {
                reloadLocalTagStrip()
                syncActiveNovelBucketToModel()
            }
        } else {
            unbookmarkedNovelVersions.removeValue(forKey: nid)
        }
    }

    // MARK: - Illust Bookmarks Fetching (Scope + Generation + Mutation-Version Guarded)

    func fetchIllustBookmarks(for restrictIndex: Int, reset: Bool) {
        var bucket = illustBuckets[restrictIndex] ?? IllustBookmarkBucket()
        if reset {
            bucket.task?.cancel()
            bucket.batchIndexTask?.cancel()
            bucket.batchIndexTask = nil
            bucket.generation &+= 1
            bucket.isLoading = true
            bucket.errorMessage = nil
        } else {
            guard !bucket.isLoading, let next = bucket.nextURL, !next.isEmpty else { return }
            bucket.isLoading = true
        }
        let gen = bucket.generation
        let cursor = reset ? nil : bucket.nextURL
        let restrict = restrictIndex == 1 ? "private" : "public"

        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        let acctKey = NativeCoreService.bookmarkAccountKey(for: expectedScope)
        let startMutationVersion = bookmarkMutationVersion
        let startSyncSeq = IllustBookmarkSyncCoordinator.shared.currentSeq
        let capturedIndexRevision = rt.bookmarkTagIndexStore.currentMutationRevision()
        let capturedIndexAtMs = Int64(Date().timeIntervalSince1970 * 1000)

        illustBuckets[restrictIndex] = bucket
        if selectedTab == .illustManga && illustRestrict == restrictIndex {
            syncIllustStatusViews()
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let uid = expectedScope.userId.flatMap(Int.init), uid > 0 else {
                if self.illustBuckets[restrictIndex]?.generation == gen {
                    self.illustBuckets[restrictIndex]?.isLoading = false
                    self.illustBuckets[restrictIndex]?.hasLoadedOnce = true
                    if self.selectedTab == .illustManga && self.illustRestrict == restrictIndex {
                        self.syncIllustStatusViews()
                    }
                }
                return
            }
            do {
                let resp = try await rt.api.getUserBookmarks(
                    userId: uid,
                    restrict: restrict,
                    tag: nil,
                    nextURL: cursor,
                    expectedScope: expectedScope
                )
                guard !Task.isCancelled,
                      self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                      self.illustBuckets[restrictIndex]?.generation == gen else {
                    return
                }

                // P1-05: Filter out works unbookmarked while this response was in-flight
                // BEFORE updating UI or writing SQLite tag index!
                let survivingIllusts = resp.illusts.filter { ill in
                    if let delVer = self.unbookmarkedWorkVersions[ill.id], delVer > startMutationVersion {
                        return false
                    }
                    if let confirmed = IllustBookmarkSyncCoordinator.shared.confirmedEntry(for: ill.id),
                       confirmed.seq > startSyncSeq,
                       !confirmed.isBookmarked {
                        return false
                    }
                    return true
                }

                // Silently index tags ONLY after scope + generation + mutation reconciliation succeed.
                // Run single-transaction batch indexing off the main thread, then reconcile tag strip on MainActor.
                let worksToIndex: [(workId: Int, tags: [BookmarkTagInput])] = survivingIllusts.map { ill in
                    (workId: ill.id, tags: ill.tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) })
                }
                if !worksToIndex.isEmpty {
                    let store = rt.bookmarkTagIndexStore
                    // Chain behind any pending batch write in the SAME bucket generation so normal pagination
                    // never cancels & drops an earlier page's tag index write. Only `reset` / account change / deinit cancels.
                    let priorTask = self.illustBuckets[restrictIndex]?.batchIndexTask
                    let indexTask = Task.detached(priority: .utility) { [weak self] in
                        await priorTask?.value
                        guard !Task.isCancelled else { return }
                        do {
                            try store.indexWorksBatch(
                                accountKey: acctKey,
                                mediaType: .illustManga,
                                works: worksToIndex,
                                updatedAtMs: capturedIndexAtMs,
                                capturedRevision: capturedIndexRevision
                            )
                        } catch {
                            NSLog("[PixAP] Failed to batch-index illust bookmark tags: %@", error.localizedDescription)
                            return
                        }
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            guard let self,
                                  self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                                  self.illustBuckets[restrictIndex]?.generation == gen else { return }
                            if self.selectedTab == .illustManga && self.illustRestrict == restrictIndex {
                                self.reloadLocalTagStrip()
                                self.applyLocalTagFilter()
                            }
                        }
                    }
                    self.illustBuckets[restrictIndex]?.batchIndexTask = indexTask
                }

                let core = NativeCoreService.shared
                let mapped = survivingIllusts.map { core.cardItem(from: $0, allowAI: true) }
                var updated = self.illustBuckets[restrictIndex] ?? IllustBookmarkBucket()
                guard updated.generation == gen else { return }
                updated.isLoading = false
                updated.hasLoadedOnce = true
                updated.errorMessage = nil
                updated.nextURL = resp.nextUrl
                if reset {
                    updated.items = mapped
                } else {
                    let existing = Set(updated.items.map(\.id))
                    updated.items.append(contentsOf: mapped.filter { !existing.contains($0.id) })
                }
                self.illustBuckets[restrictIndex] = updated
                if reset && !updated.items.isEmpty {
                    NativeFeedDiskCache.save(
                        BookmarkIllustDiskSnapshot(artworks: Array(updated.items.prefix(40))),
                        slot: self.illustBookmarkSnapshotSlot(for: restrictIndex)
                    )
                }
                if self.selectedTab == .illustManga && self.illustRestrict == restrictIndex {
                    self.reloadLocalTagStrip()
                    self.applyLocalTagFilter()
                }
            } catch is CancellationError {
                if self.illustBuckets[restrictIndex]?.generation == gen {
                    self.illustBuckets[restrictIndex]?.isLoading = false
                    if self.selectedTab == .illustManga && self.illustRestrict == restrictIndex {
                        self.syncIllustStatusViews()
                    }
                }
            } catch {
                guard self.illustBuckets[restrictIndex]?.generation == gen else { return }
                self.illustBuckets[restrictIndex]?.isLoading = false
                self.illustBuckets[restrictIndex]?.errorMessage = error.localizedDescription
                if self.selectedTab == .illustManga && self.illustRestrict == restrictIndex {
                    self.syncIllustStatusViews()
                }
            }
        }
        illustBuckets[restrictIndex]?.task = task
    }

    // MARK: - Novel Bookmarks & Markers Fetching (Per-SubTab Isolated)

    func syncActiveNovelBucketToModel() {
        swiftUIModel.isNovelMarkersMode = (novelSubTab == 2)
        if novelSubTab == 2 {
            swiftUIModel.markedNovels = novelMarkersBucket.items
            swiftUIModel.isLoadingNovels = novelMarkersBucket.isLoading
            swiftUIModel.hasMoreNovels = novelMarkersBucket.nextURL?.isEmpty == false
            swiftUIModel.novelErrorMessage = novelMarkersBucket.errorMessage
        } else {
            let b = novelBuckets[novelSubTab] ?? NovelListBucket()
            let hasFilter = !selectedNovelTagsJP.isEmpty || !excludedNovelTagsJP.isEmpty
            let filteredNovels: [PixivNovel]
            if hasFilter {
                let unionTags = selectedNovelTagsJP.union(excludedNovelTagsJP)
                let tagMap = matchedIndexedWorkIDs(mediaType: .novel, tagsJP: unionTags)
                filteredNovels = b.items.filter { novel in
                    var workTags = Set(novel.tags.map(\.name))
                    for tagJP in unionTags where tagMap[tagJP]?.contains(novel.id) == true {
                        workTags.insert(tagJP)
                    }
                    return BookmarkTagFilterEngine.matches(
                        workTags: workTags,
                        included: selectedNovelTagsJP,
                        excluded: excludedNovelTagsJP,
                        matchAll: novelTagMatchAll
                    )
                }
            } else {
                filteredNovels = b.items
            }
            swiftUIModel.novels = filteredNovels
            swiftUIModel.isLoadingNovels = b.isLoading
            swiftUIModel.hasMoreNovels = b.nextURL?.isEmpty == false
            swiftUIModel.hasActiveNovelTagFilter = hasFilter
            swiftUIModel.novelErrorMessage = b.errorMessage

            if selectedTab == .novel,
               hasFilter,
               filteredNovels.count < 6,
               novelTagFilterAutoFillPagesRemaining > 0,
               !b.isLoading,
               let next = b.nextURL, !next.isEmpty {
                novelTagFilterAutoFillPagesRemaining -= 1
                fetchNovelBookmarks(for: novelSubTab, reset: false)
            }
        }
    }

    func fetchNovelBookmarks(for subTab: Int, reset: Bool) {
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        let startMutationVersion = bookmarkMutationVersion

        if subTab == 2 {
            if reset {
                novelMarkersBucket.task?.cancel()
                novelMarkersBucket.generation &+= 1
                novelMarkersBucket.isLoading = true
                novelMarkersBucket.errorMessage = nil
            } else {
                guard !novelMarkersBucket.isLoading, let next = novelMarkersBucket.nextURL, !next.isEmpty else { return }
                novelMarkersBucket.isLoading = true
            }
            let gen = novelMarkersBucket.generation
            let cursor = reset ? nil : novelMarkersBucket.nextURL
            if selectedTab == .novel && novelSubTab == 2 { syncActiveNovelBucketToModel() }

            novelMarkersBucket.task = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let resp = try await rt.api.getNovelMarkers(nextURL: cursor, expectedScope: expectedScope)
                    guard !Task.isCancelled,
                          self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                          self.novelMarkersBucket.generation == gen else { return }
                    self.novelMarkersBucket.isLoading = false
                    self.novelMarkersBucket.hasLoadedOnce = true
                    self.novelMarkersBucket.errorMessage = nil
                    self.novelMarkersBucket.nextURL = resp.nextUrl
                    if reset {
                        self.novelMarkersBucket.items = resp.markedNovels
                    } else {
                        let existing = Set(self.novelMarkersBucket.items.map(\.novel.id))
                        self.novelMarkersBucket.items.append(contentsOf: resp.markedNovels.filter { !existing.contains($0.novel.id) })
                    }
                    if self.selectedTab == .novel && self.novelSubTab == 2 { self.syncActiveNovelBucketToModel() }
                } catch is CancellationError {
                    if self.novelMarkersBucket.generation == gen {
                        self.novelMarkersBucket.isLoading = false
                        if self.selectedTab == .novel && self.novelSubTab == 2 { self.syncActiveNovelBucketToModel() }
                    }
                } catch {
                    guard self.novelMarkersBucket.generation == gen else { return }
                    self.novelMarkersBucket.isLoading = false
                    self.novelMarkersBucket.errorMessage = error.localizedDescription
                    if self.selectedTab == .novel && self.novelSubTab == 2 { self.syncActiveNovelBucketToModel() }
                }
            }
            return
        }

        var bucket = novelBuckets[subTab] ?? NovelListBucket()
        if reset {
            bucket.task?.cancel()
            bucket.batchIndexTask?.cancel()
            bucket.batchIndexTask = nil
            bucket.generation &+= 1
            bucket.isLoading = true
            bucket.errorMessage = nil
        } else {
            guard !bucket.isLoading, let next = bucket.nextURL, !next.isEmpty else { return }
            bucket.isLoading = true
        }
        let gen = bucket.generation
        let cursor = reset ? nil : bucket.nextURL
        let capturedIndexRevision = rt.bookmarkTagIndexStore.currentMutationRevision()
        let capturedIndexAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        novelBuckets[subTab] = bucket
        if selectedTab == .novel && novelSubTab == subTab { syncActiveNovelBucketToModel() }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let uid = expectedScope.userId.flatMap(Int.init), uid > 0 else {
                if self.novelBuckets[subTab]?.generation == gen {
                    self.novelBuckets[subTab]?.isLoading = false
                    self.novelBuckets[subTab]?.hasLoadedOnce = true
                    if self.selectedTab == .novel && self.novelSubTab == subTab { self.syncActiveNovelBucketToModel() }
                }
                return
            }
            do {
                let resp = try await rt.api.getUserBookmarkNovels(
                    userId: uid,
                    restrict: subTab == 1 ? "private" : "public",
                    nextURL: cursor,
                    expectedScope: expectedScope
                )
                guard !Task.isCancelled,
                      self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                      self.novelBuckets[subTab]?.generation == gen else { return }
                let surviving = resp.novels.filter { novel in
                    if let delVer = self.unbookmarkedNovelVersions[novel.id], delVer > startMutationVersion {
                        return false
                    }
                    return true
                }
                let acctKey = NativeCoreService.bookmarkAccountKey(for: expectedScope)
                let worksToIndex: [(workId: Int, tags: [BookmarkTagInput])] = surviving.map { novel in
                    (workId: novel.id, tags: novel.tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) })
                }
                if !worksToIndex.isEmpty {
                    let store = rt.bookmarkTagIndexStore
                    // Chain behind any pending batch write in the SAME bucket generation so normal pagination
                    // never cancels & drops an earlier page's tag index write.
                    let priorTask = self.novelBuckets[subTab]?.batchIndexTask
                    let indexTask = Task.detached(priority: .utility) { [weak self] in
                        await priorTask?.value
                        guard !Task.isCancelled else { return }
                        do {
                            try store.indexWorksBatch(
                                accountKey: acctKey,
                                mediaType: .novel,
                                works: worksToIndex,
                                updatedAtMs: capturedIndexAtMs,
                                capturedRevision: capturedIndexRevision
                            )
                        } catch {
                            NSLog("[PixAP] Failed to batch-index novel bookmark tags: %@", error.localizedDescription)
                            return
                        }
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            guard let self,
                                  self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                                  self.novelBuckets[subTab]?.generation == gen else { return }
                            if self.selectedTab == .novel && self.novelSubTab == subTab {
                                self.reloadLocalTagStrip()
                                self.syncActiveNovelBucketToModel()
                            }
                        }
                    }
                    self.novelBuckets[subTab]?.batchIndexTask = indexTask
                }
                var updated = self.novelBuckets[subTab] ?? NovelListBucket()
                guard updated.generation == gen else { return }
                updated.isLoading = false
                updated.hasLoadedOnce = true
                updated.errorMessage = nil
                updated.nextURL = resp.nextUrl
                if reset {
                    updated.items = surviving
                } else {
                    let existing = Set(updated.items.map(\.id))
                    updated.items.append(contentsOf: surviving.filter { !existing.contains($0.id) })
                }
                self.novelBuckets[subTab] = updated
                if self.selectedTab == .novel && self.novelSubTab == subTab {
                    self.reloadLocalTagStrip()
                    self.syncActiveNovelBucketToModel()
                }
            } catch is CancellationError {
                if self.novelBuckets[subTab]?.generation == gen {
                    self.novelBuckets[subTab]?.isLoading = false
                    if self.selectedTab == .novel && self.novelSubTab == subTab { self.syncActiveNovelBucketToModel() }
                }
            } catch {
                guard self.novelBuckets[subTab]?.generation == gen else { return }
                self.novelBuckets[subTab]?.isLoading = false
                self.novelBuckets[subTab]?.errorMessage = error.localizedDescription
                if self.selectedTab == .novel && self.novelSubTab == subTab { self.syncActiveNovelBucketToModel() }
            }
        }
        novelBuckets[subTab]?.task = task
    }

    // MARK: - Watchlist Fetching (Independent Manga & Novel Cursors + Error Retention)

    func syncWatchlistBucketsToModel() {
        swiftUIModel.mangaSeries = watchlistMangaBucket.items
        swiftUIModel.novelSeries = watchlistNovelBucket.items
        swiftUIModel.isLoadingMangaWatchlist = watchlistMangaBucket.isLoading
        swiftUIModel.isLoadingNovelWatchlist = watchlistNovelBucket.isLoading
        swiftUIModel.hasMoreMangaWatchlist = watchlistMangaBucket.nextURL?.isEmpty == false
        swiftUIModel.hasMoreNovelWatchlist = watchlistNovelBucket.nextURL?.isEmpty == false
        swiftUIModel.mangaWatchlistError = watchlistMangaBucket.errorMessage
        swiftUIModel.novelWatchlistError = watchlistNovelBucket.errorMessage
    }

    func fetchWatchlistManga(reset: Bool) {
        if reset {
            watchlistMangaBucket.task?.cancel()
            watchlistMangaBucket.generation &+= 1
            watchlistMangaBucket.isLoading = true
            watchlistMangaBucket.errorMessage = nil
        } else {
            guard !watchlistMangaBucket.isLoading, let next = watchlistMangaBucket.nextURL, !next.isEmpty else { return }
            watchlistMangaBucket.isLoading = true
        }
        let gen = watchlistMangaBucket.generation
        let cursor = reset ? nil : watchlistMangaBucket.nextURL
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        syncWatchlistBucketsToModel()

        watchlistMangaBucket.task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resp = try await rt.api.getWatchlistManga(nextURL: cursor, expectedScope: expectedScope)
                guard !Task.isCancelled,
                      self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                      self.watchlistMangaBucket.generation == gen else { return }
                self.watchlistMangaBucket.isLoading = false
                self.watchlistMangaBucket.hasLoadedOnce = true
                self.watchlistMangaBucket.errorMessage = nil
                self.watchlistMangaBucket.nextURL = resp.nextUrl
                if reset {
                    self.watchlistMangaBucket.items = resp.series
                } else {
                    let existing = Set(self.watchlistMangaBucket.items.map(\.id))
                    self.watchlistMangaBucket.items.append(contentsOf: resp.series.filter { !existing.contains($0.id) })
                }
                self.syncWatchlistBucketsToModel()
            } catch is CancellationError {
                if self.watchlistMangaBucket.generation == gen {
                    self.watchlistMangaBucket.isLoading = false
                    self.syncWatchlistBucketsToModel()
                }
            } catch {
                guard self.watchlistMangaBucket.generation == gen else { return }
                self.watchlistMangaBucket.isLoading = false
                self.watchlistMangaBucket.errorMessage = error.localizedDescription
                self.syncWatchlistBucketsToModel()
            }
        }
    }

    func fetchWatchlistNovel(reset: Bool) {
        if reset {
            watchlistNovelBucket.task?.cancel()
            watchlistNovelBucket.generation &+= 1
            watchlistNovelBucket.isLoading = true
            watchlistNovelBucket.errorMessage = nil
        } else {
            guard !watchlistNovelBucket.isLoading, let next = watchlistNovelBucket.nextURL, !next.isEmpty else { return }
            watchlistNovelBucket.isLoading = true
        }
        let gen = watchlistNovelBucket.generation
        let cursor = reset ? nil : watchlistNovelBucket.nextURL
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        syncWatchlistBucketsToModel()

        watchlistNovelBucket.task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resp = try await rt.api.getWatchlistNovel(nextURL: cursor, expectedScope: expectedScope)
                guard !Task.isCancelled,
                      self.isScopeStillCurrent(runtime: rt, expectedScope: expectedScope),
                      self.watchlistNovelBucket.generation == gen else { return }
                self.watchlistNovelBucket.isLoading = false
                self.watchlistNovelBucket.hasLoadedOnce = true
                self.watchlistNovelBucket.errorMessage = nil
                self.watchlistNovelBucket.nextURL = resp.nextUrl
                if reset {
                    self.watchlistNovelBucket.items = resp.series
                } else {
                    let existing = Set(self.watchlistNovelBucket.items.map(\.id))
                    self.watchlistNovelBucket.items.append(contentsOf: resp.series.filter { !existing.contains($0.id) })
                }
                self.syncWatchlistBucketsToModel()
            } catch is CancellationError {
                if self.watchlistNovelBucket.generation == gen {
                    self.watchlistNovelBucket.isLoading = false
                    self.syncWatchlistBucketsToModel()
                }
            } catch {
                guard self.watchlistNovelBucket.generation == gen else { return }
                self.watchlistNovelBucket.isLoading = false
                self.watchlistNovelBucket.errorMessage = error.localizedDescription
                self.syncWatchlistBucketsToModel()
            }
        }
    }

    // MARK: - Navigation Helpers

    func openNovel(novelId: Int, preloaded: PixivNovel?) {
        PixAPNovelZoomPresenter.present(novelId: novelId, preloadedNovel: preloaded, from: self, sourceGroup: "bookmarks_novel")
    }

    func openAuthor(user: PixivUser) {
        guard user.id > 0 else { return }
        let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(user.profileImageUrls.medium)
        let vc = UserProfileViewController(
            userId: user.id, initialName: user.name, initialAvatarPath: p,
            initialAvatarUrl: u, initialFollowed: user.isFollowed,
            entrySourceMode: .novel
        )
        PixAPProfileZoomPresenter.present(vc, userId: user.id, from: self)
    }

    func openNovelSeries(_ seriesId: Int) {
        PixAPSeriesZoomPresenter.presentNovelSeries(seriesId: seriesId, from: self)
    }

    func openMangaSeries(seriesId: Int, title: String) {
        PixAPSeriesZoomPresenter.presentMangaSeries(seriesId: seriesId, title: title, initialWatchlisted: true, from: self)
    }

    func toggleNovelBookmark(novel: PixivNovel, isPrivate: Bool) {
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        Task {
            let target = isPrivate ? true : !novel.isBookmarked
            do {
                try await rt.api.setNovelBookmark(
                    novelId: novel.id,
                    bookmarked: target,
                    restrict: isPrivate ? "private" : "public",
                    expectedScope: expectedScope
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
                        userInfo: ["novelId": novel.id, "bookmarked": target]
                    )
                }
            } catch {
                await MainActor.run { NativeHUD.showError(error.localizedDescription) }
            }
        }
    }
}
