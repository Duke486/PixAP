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
        /// Page side margin (device class) and grid spacing (container width
        /// >= 600), injected by the host so the SwiftUI novel / watchlist grids
        /// land on the same edge as the artwork waterfall in split view and
        /// landscape — `isWideLayout` (>= 680) only decides column count /
        /// cover size, never margins. Margin only, no safe-area component:
        /// these hosts keep SwiftUI safe-area insetting, unlike the feed host.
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
    }

    struct NovelListBucket {
        var items: [PixivNovel] = []
        var nextURL: String?
        var isLoading = false
        var hasLoadedOnce = false
        var errorMessage: String?
        var generation: UInt64 = 0
        var task: Task<Void, Never>?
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
            onRetryNovel: { [weak self] in self?.fetchWatchlistNovel(reset: true) }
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
        navigationController?.popViewController(animated: true)
    }

    func refreshChrome() {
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

        let pad = UIDevice.current.isPadOrMac(for: view.bounds.size)
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: pad)
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        // Same edge rule as feed / ranking: page margin plus safe-area / rail,
        // so the grid edge never slides under the rail or notch.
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
        guard displayedArtworks.indices.contains(indexPath.item) else { return }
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

// MARK: - SwiftUI Bridge & Sub-Views

struct NativeBookmarksContainerView: View {
    let title: String

    var body: some View {
        // 用户决策：仅垂直方向忽略安全区，水平边界严格留在 iPad 分栏二级页面内，确保顶部切换器与筛选器在二级页内居中。
        BookmarksControllerRepresentable()
            .ignoresSafeArea(edges: [.top, .bottom])
            .toolbar(.hidden, for: .navigationBar)
            .pixapDisableInteractiveContentPop()
            .accessibilityIdentifier("settings-page-bookmarks")
    }
}

private struct BookmarksControllerRepresentable: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UnifiedBookmarksViewController {
        UnifiedBookmarksViewController()
    }
    func updateUIViewController(_ uiViewController: UnifiedBookmarksViewController, context: Context) {}
}

struct UnifiedBookmarksNovelView: View {
    @ObservedObject var model: UnifiedBookmarksViewController.BookmarksSwiftUIModel
    let onTapNovel: (PixivNovel) -> Void
    let onTapMarker: (PixivMarkedNovel) -> Void
    let onTapAuthor: (PixivUser) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onLoadMore: () -> Void
    let onContinueTagSearch: () -> Void
    let onRetry: () -> Void

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        let isWide = model.isWideLayout
        let novelSpacing = model.gridSpacing
        let gridCols = isWide
            ? [GridItem(.flexible(), spacing: novelSpacing, alignment: .top), GridItem(.flexible(), spacing: novelSpacing, alignment: .top)]
            : [GridItem(.flexible())]
        ScrollView {
            Group {
                if let err = model.novelErrorMessage,
                   (model.isNovelMarkersMode ? model.markedNovels.isEmpty : model.novels.isEmpty),
                   !model.isLoadingNovels {
                    VStack(spacing: 12) {
                        Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button(PixAPL10n.text("retry", language: lang, fallback: "重试"), action: onRetry)
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 72)
                    .padding(.horizontal, 24)
                } else if model.isNovelMarkersMode {
                    if model.markedNovels.isEmpty && !model.isLoadingNovels {
                        Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                            .font(.callout)
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 72)
                    } else {
                        LazyVGrid(columns: gridCols, spacing: novelSpacing) {
                            ForEach(model.markedNovels, id: \.novel.id) { item in
                                NovelCardRowView(
                                    novel: item.novel, allowAI: true, isLargeCover: isWide, zoomSourceGroup: "bookmarks_novel",
                                    onTap: { onTapMarker(item) },
                                    onTapAuthor: { onTapAuthor(item.novel.user) },
                                    onTapSeries: onTapSeries,
                                    onToggleBookmark: { isPrivate in onToggleBookmark(item.novel, isPrivate) }
                                )
                                .onAppear {
                                    if item.novel.id == model.markedNovels.last?.novel.id && model.hasMoreNovels {
                                        onLoadMore()
                                    }
                                }
                            }
                        }
                        .padding(.leading, model.horizontalLeadingInset)
                        .padding(.trailing, model.horizontalTrailingInset)
                    }
                } else {
                    if model.novels.isEmpty && !model.isLoadingNovels {
                        VStack(spacing: 12) {
                            Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            if model.hasActiveNovelTagFilter && model.hasMoreNovels {
                                Button(PixAPL10n.text("bookmark_tag_continue_search", language: lang, fallback: "继续查找更多匹配"), action: onContinueTagSearch)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 72)
                    } else {
                        LazyVGrid(columns: gridCols, spacing: novelSpacing) {
                            ForEach(model.novels, id: \.id) { novel in
                                NovelCardRowView(
                                    novel: novel, allowAI: true, isLargeCover: isWide, zoomSourceGroup: "bookmarks_novel",
                                    onTap: { onTapNovel(novel) },
                                    onTapAuthor: { onTapAuthor(novel.user) },
                                    onTapSeries: onTapSeries,
                                    onToggleBookmark: { isPrivate in onToggleBookmark(novel, isPrivate) }
                                )
                                .onAppear {
                                    if novel.id == model.novels.last?.id && model.hasMoreNovels {
                                        onLoadMore()
                                    }
                                }
                            }
                        }
                        .padding(.leading, model.horizontalLeadingInset)
                        .padding(.trailing, model.horizontalTrailingInset)
                    }
                }
                if model.isLoadingNovels { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20) }
            }
            .padding(.top, 6)
            .padding(.bottom, 16)
        }
    }
}
