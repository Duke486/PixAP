import PixAPCore
import UIKit

// MARK: - Passthrough Header Containers

private final class QuickViewPassthroughStackView: UIStackView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

// MARK: - QuickViewViewController

/// Pure Swift native QuickView / Library tab (`收藏 / 动态 / 追更 / 关注`) replacing
/// Flutter `NewPage` + `BookmarkPage` + `NewIllustPage` + `WatchlistPage` + `FollowList`
/// and retiring the hybrid `QuickViewTopBar` overlay.
final class QuickViewViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    enum SubTab: Int, CaseIterable {
        case bookmark = 0
        case activity = 1
        case watchlist = 2
        case following = 3

        static func fromSettingKey(_ key: String) -> SubTab {
            switch key {
            case "activity": return .activity
            case "watchlist": return .watchlist
            case "following": return .following
            default: return .bookmark
            }
        }

        var quickViewTab: QuickViewTab {
            switch self {
            case .bookmark: return .bookmark
            case .activity: return .activity
            case .watchlist: return .watchlist
            case .following: return .following
            }
        }

        var title: String {
            let lang = PixAPRuntime.shared.settings.language
            switch self {
            case .bookmark: return PixAPL10n.text("bookmark", language: lang, fallback: "收藏")
            case .activity: return PixAPL10n.text("news", language: lang, fallback: "动态")
            case .watchlist: return PixAPL10n.text("quick_view_watchlist", language: lang, fallback: "追更")
            case .following: return PixAPL10n.text("quick_view_following", language: lang, fallback: "关注")
            }
        }

        var hasFilterBar: Bool { self != .watchlist }

        var filterTitles: [String] {
            let lang = PixAPRuntime.shared.settings.language
            let pub = PixAPL10n.text("public", language: lang, fallback: "公开")
            let priv = PixAPL10n.text("private", language: lang, fallback: "非公开")
            let all = PixAPL10n.text("all", language: lang, fallback: "全部")
            switch self {
            case .bookmark, .following: return [pub, priv]
            case .activity: return [all, pub, priv]
            case .watchlist: return []
            }
        }

        func restrictKey(for filterIndex: Int) -> String {
            switch self {
            case .activity:
                let list = ["all", "public", "private"]
                return list[min(max(0, filterIndex), list.count - 1)]
            default:
                return filterIndex == 1 ? "private" : "public"
            }
        }
    }

    var onRequestLogin: (() -> Void)?

    /// Extra leading inset reserved for the floating iPad Liquid Glass navigation rail.
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            additionalSafeAreaInsets.left = railInset
            if isViewLoaded {
                applyLayoutMetrics()
            }
        }
    }

    // Tab & Filter state
    var currentTab: SubTab = .bookmark
    private var filterIndices: [SubTab: Int] = [.bookmark: 0, .activity: 0, .watchlist: 0, .following: 0]
    private var selectedBookmarkTag: String?
    private var bookmarkTags: [PixivBookmarkTag] = []
    private var bookmarkTagsGeneration = 0

    // Per-tab data caches
    var loggedIn = true
    private var bookmarkItems: [ArtworkCardItem] = []
    private var bookmarkNextUrl: String?
    private var activityItems: [ArtworkCardItem] = []
    private var activityNextUrl: String?
    var watchlistItems: [WatchlistSeriesItem] = []
    private var watchlistNextUrl: String?
    private var watchlistNsfwBySeriesId: [Int: Bool] = [:]
    var followingItems: [UserPreviewItem] = []
    private var followingNextUrl: String?
    private var loadedTabs: Set<SubTab> = []
    private var loadingTabs: Set<SubTab> = []
    private var requestTokens: [SubTab: Int] = [:]
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var pendingTranslationReload = false

    private weak var activePager: ArtworkPagerViewController?
    private var activeArtistZoomID: Int?
    private var artworkPrefetcher: ArtworkFeedPrefetcher?

    // MARK: - Local Disk Snapshot Models (0ms Cold-Start Hydration)

    // 用户决策：QuickView 冷启必须保留 NativeFeedDiskCache 本地磁盘快照水合，先秒开展示再静默刷新，严禁重构时误删。
    private struct CachedWatchlistSeriesItem: Codable, Sendable {
        let id: Int
        let title: String
        let latestContentId: Int
        let count: Int
        let updatedAt: String
        let userId: Int
        let authorName: String
        let coverPath: String?
        let coverUrl: String?
        let avatarPath: String?
        let avatarUrl: String?

        init(item: WatchlistSeriesItem) {
            self.id = item.id
            self.title = item.title
            self.latestContentId = item.latestContentId
            self.count = item.count
            self.updatedAt = item.updatedAt
            self.userId = item.userId
            self.authorName = item.authorName
            self.coverPath = item.coverPath
            self.coverUrl = item.coverUrl
            self.avatarPath = item.avatarPath
            self.avatarUrl = item.avatarUrl
        }

        func toModel() -> WatchlistSeriesItem {
            WatchlistSeriesItem(
                id: id,
                title: title,
                latestContentId: latestContentId,
                count: count,
                updatedAt: updatedAt,
                userId: userId,
                authorName: authorName,
                coverPath: coverPath,
                coverUrl: coverUrl,
                avatarPath: avatarPath,
                avatarUrl: avatarUrl
            )
        }
    }

    private struct CachedUserPreviewItem: Codable, Sendable {
        let id: Int
        let name: String
        let account: String
        let avatarPath: String?
        let avatarUrl: String?
        let isFollowed: Bool
        var illusts: [ArtworkCardItem]

        init(item: UserPreviewItem) {
            self.id = item.id
            self.name = item.name
            self.account = item.account
            self.avatarPath = item.avatarPath
            self.avatarUrl = item.avatarUrl
            self.isFollowed = item.isFollowed
            self.illusts = item.illusts
        }

        func toModel() -> UserPreviewItem {
            UserPreviewItem(
                id: id,
                name: name,
                account: account,
                avatarPath: avatarPath,
                avatarUrl: avatarUrl,
                isFollowed: isFollowed,
                illusts: illusts
            )
        }
    }

    private struct QuickViewDiskSnapshot: Codable, Sendable, FeedSnapshotFilterable {
        var artworks: [ArtworkCardItem]?
        let series: [CachedWatchlistSeriesItem]?
        var users: [CachedUserPreviewItem]?
        let config: FeedDisplayConfig

        mutating func reapplyLiveContentFilter(allowAI: Bool) {
            if let artworks {
                self.artworks = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: allowAI)
            }
            if var users {
                for idx in users.indices {
                    users[idx].illusts = NativeFeedDiskCache.reapplyLiveContentFilter(
                        to: users[idx].illusts,
                        allowAI: allowAI
                    )
                }
                self.users = users
            }
        }
    }

    private static let allDiskCacheSlots: [String] = [
        "quickview_follow",
        "quickview_follow_public",
        "quickview_follow_private",
        "quickview_bookmark_public",
        "quickview_bookmark_private",
        "quickview_watchlist",
        "quickview_following_public",
        "quickview_following_private",
    ]

    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    // 用户决策：收藏/关注页的公开与非公开切换必须使用单层液态玻璃 LiquidGlassSegmentedControl 直达胶囊，严禁改为二级下拉菜单。
    // 用户决策：速览所有含筛选胶囊的分栏（收藏、动态、关注）保持现有位置不变；上滑浏览内容时平滑自动隐藏筛选栏并透传点击，轻微下滑、位于/回到顶部或切换分栏时重新浮现。
    private let headerStack = QuickViewPassthroughStackView()
    private let primaryControl = LiquidGlassSegmentedControl(items: SubTab.allCases.map(\.title))
    private let filterRowContainer = PassthroughContainerView()
    private let filterRow = QuickViewPassthroughStackView()
    private let filterControl = LiquidGlassSegmentedControl()
    private let tagFilterButton = UIButton(type: .system)
    private var suppressControlEvents = false
    private var isFilterBarHidden = false
    private var lastScrollOffsetY: CGFloat = 0
    private var filterScrollAnchorY: CGFloat = 0
    private var filterScrollDirection: Int = 0
    private var filterBarAnimationToken = 0
    private var scrollFilterUpdateSuppressionDepth = 0
    private var lastLayoutBoundsSize: CGSize = .zero
    private var didApplyInitialArtworkOffset = false
    private var didApplyInitialListOffset = false
    private static let watchlistR18Regex = try? NSRegularExpression(
        pattern: #"(?i)(?:^|[\s\[\(【「（/_-])(?:r-?18g?|18禁|nsfw)(?:$|[\s\]\)】」）/_-])"#
    )

    // Lists
    private let waterfallLayout = WaterfallLayout()
    private lazy var artworkCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    let artworkRefresh = UIRefreshControl()
    private var directDownloadLongPressHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?
    private var bookmarkSync = FeedBookmarkSyncTracker()

    private let listLayout = UICollectionViewFlowLayout()
    lazy var listCollectionView = UICollectionView(frame: .zero, collectionViewLayout: listLayout)
    let listRefresh = UIRefreshControl()

    // Status & Guest UI
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()
    private let guestContainer = UIStackView()
    private let guestTitleLabel = UILabel()
    private let guestSubtitleLabel = UILabel()
    private let guestLoginButton = UIButton(type: .system)
    private var tabErrors: [SubTab: String] = [:]

    private var isPad: Bool { UIDevice.current.isPadOrMac(for: view.bounds.size) && view.bounds.width >= 600 }

    private var activeArtworks: [ArtworkCardItem] {
        currentTab == .activity ? activityItems : bookmarkItems
    }

    private var activeScrollView: UIScrollView {
        (currentTab == .bookmark || currentTab == .activity)
            ? artworkCollectionView
            : listCollectionView
    }

    init() {
        let settings = PixAPRuntime.shared.settings
        if settings.welcomePageType == "quick_view" {
            // 用户决策：启动页设为速览具体子页（如动态/追更/关注）时，冷启即定位并直接水合该子页磁盘快照。
            self.currentTab = SubTab.fromSettingKey(settings.welcomeQuickViewTab)
        }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init()")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        view.accessibilityIdentifier = "native-quick-view"
        config = liveDisplayConfig()

        buildCollectionViews()
        buildStatusViews()
        buildHeader()
        withScrollFilterUpdatesSuppressed {
            syncFilterControls()
            // 用户决策：QuickView 冷启必须保留 NativeFeedDiskCache 本地磁盘快照水合，先秒开展示再静默刷新，严禁重构时误删。
            hydrateSnapshotIfAvailable(for: currentTab)
            updateActiveListVisibility()
        }
        resetFilterBarForCurrentTab(animated: false)

        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationStateDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationCacheDidClear,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleCoreStateDidChange(_:)),
            name: .pixapMuteDidChange,
            object: nil
        )
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapSettingsDidChange, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleIllustBookmarkDidChange(_:)))
        directDownloadLongPressHandler = ArtworkCardDirectDownloadLongPressHandler(collectionView: artworkCollectionView) { [weak self] indexPath in
            guard let self else { return nil }
            let items = self.activeArtworks
            return items.indices.contains(indexPath.item) ? items[indexPath.item] : nil
        }
        // 用户决策：速览 1 级细分页（收藏 / 动态 / 追更 / 关注）默认支持左右滑动切换，严格不切换 2 级公开/非公开筛选。
        subTabSwipeCoordinator = SubTabHorizontalSwipeCoordinator(
            hostView: view,
            isEnabled: { [weak self] in self?.loggedIn ?? false },
            canStep: { [weak self] delta in self.map { SubTab(rawValue: $0.currentTab.rawValue + delta) != nil } ?? false },
            onStep: { [weak self] delta in
                guard let self, let next = SubTab(rawValue: self.currentTab.rawValue + delta) else { return }
                self.primaryControl.setSelectedIndex(next.rawValue, animated: true); self.primaryControl.sendActions(for: .valueChanged)
            },
            contentViewProvider: { [weak self] in self?.activeScrollView },
            companionViewsProvider: { [weak self] in self.map { [$0.loadingIndicator, $0.emptyLabel] } ?? [] },
            segmentedControlsProvider: { [weak self] in self.map { [$0.primaryControl] } ?? [] })
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.requiresLayoutRefresh && !category.requiresFeedRefetch {
                config = liveDisplayConfig()
                applyLayoutMetrics()
                waterfallLayout.invalidateLayout()
                if isPixAPActivelyVisible {
                    artworkCollectionView.reloadData()
                    listCollectionView.reloadData()
                } else {
                    pendingTranslationReload = true
                }
                return
            }
            guard category.requiresFeedRefetch else { return }
        }
        withScrollFilterUpdatesSuppressed {
            suppressControlEvents = true
            primaryControl.configure(titles: SubTab.allCases.map(\.title), selectedIndex: currentTab.rawValue)
            suppressControlEvents = false
            syncFilterControls()
            updateHeaderAxis()
        }
        updateGuestCopy()
        updateEmptyState()
        resetFilterBarForCurrentTab(animated: false)
        loadedTabs.removeAll()
        if isPixAPActivelyVisible {
            fetch(tab: currentTab, reset: true, force: true)
        } else {
            pendingTranslationReload = true
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateGuestCopy()
        syncNsfwModeFromDefaults()
        if !loadedTabs.contains(currentTab) && !loadingTabs.contains(currentTab) {
            fetch(tab: currentTab, reset: true)
            if currentTab == .bookmark {
                fetchBookmarkTags()
            }
        }
        if pendingTranslationReload {
            pendingTranslationReload = false
            artworkCollectionView.reloadData()
            listCollectionView.reloadData()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artworkPrefetcher?.cancelAll()
    }

    private func syncNsfwModeFromDefaults() {
        let saved = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
        guard saved != config.effectiveNsfwMode else { return }
        config = FeedDisplayConfig(
            columns: config.columns,
            pureImageMode: config.pureImageMode,
            showAIBadge: config.showAIBadge,
            nsfwMode: saved
        )
        artworkCollectionView.reloadData()
        listCollectionView.reloadData()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        withScrollFilterUpdatesSuppressed {
            updateHeaderAxis()
            applyLayoutMetrics()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let currentSize = view.bounds.size
        let boundsChanged = currentSize.width > 1 && currentSize.height > 1 && currentSize != lastLayoutBoundsSize
        if boundsChanged {
            lastLayoutBoundsSize = currentSize
            let live = liveDisplayConfig()
            if live.columns != waterfallLayout.defaultColumns || live.columns != config.columns {
                config = live
                waterfallLayout.defaultColumns = max(1, live.columns)
                waterfallLayout.invalidateLayout()
            }
        }
        withScrollFilterUpdatesSuppressed {
            updateHeaderAxis()
            applyLayoutMetrics()
            applyInitialScrollOffsetIfNeeded()
        }
        if boundsChanged {
            listLayout.invalidateLayout()
            syncFilterScrollAnchor(for: activeScrollView)
            if isPad && isFilterBarHidden && currentTab.hasFilterBar { setFilterBarHidden(false, animated: false, forceApply: true) }
        }
    }

    private func applyInitialScrollOffsetIfNeeded() {
        guard isViewLoaded, view.bounds.height > 1 else { return }
        if !didApplyInitialArtworkOffset,
           artworkCollectionView.window != nil,
           artworkCollectionView.adjustedContentInset.top > 0,
           !artworkCollectionView.isDragging,
           !artworkCollectionView.isDecelerating {
            didApplyInitialArtworkOffset = true
            let top = CGPoint(
                x: -artworkCollectionView.adjustedContentInset.left,
                y: -artworkCollectionView.adjustedContentInset.top
            )
            artworkCollectionView.setContentOffset(top, animated: false)
            if currentTab == .bookmark || currentTab == .activity {
                syncFilterScrollAnchor(for: artworkCollectionView)
            }
        }
        if !didApplyInitialListOffset,
           listCollectionView.window != nil,
           listCollectionView.adjustedContentInset.top > 0,
           !listCollectionView.isDragging,
           !listCollectionView.isDecelerating {
            didApplyInitialListOffset = true
            let top = CGPoint(
                x: -listCollectionView.adjustedContentInset.left,
                y: -listCollectionView.adjustedContentInset.top
            )
            listCollectionView.setContentOffset(top, animated: false)
            if currentTab == .watchlist || currentTab == .following {
                syncFilterScrollAnchor(for: listCollectionView)
            }
        }
    }

    private func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size
            : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            artworkCollectionView.reloadData()
            listCollectionView.reloadData()
        } else {
            pendingTranslationReload = true
        }
    }

    // MARK: - Public Shell Triggers

    func scrollToTop() {
        guard isViewLoaded else { return }
        let target = activeScrollView
        let top = CGPoint(x: 0, y: -target.adjustedContentInset.top)
        target.setContentOffset(top, animated: !UIAccessibility.isReduceMotionEnabled)
        syncFilterScrollAnchor(for: target)
        if !currentTab.filterTitles.isEmpty {
            setFilterBarHidden(false, animated: true)
        }
    }

    func refreshForAccountChange() {
        SubTab.allCases.forEach { requestTokens[$0] = (requestTokens[$0] ?? 0) + 1 }
        loadingTabs.removeAll(); artworkPrefetcher?.cancelAll()
        clearDiskSnapshots(); loadedTabs.removeAll()
        bookmarkItems = []; bookmarkNextUrl = nil
        activityItems = []; activityNextUrl = nil
        watchlistItems = []; watchlistNextUrl = nil; watchlistNsfwBySeriesId.removeAll()
        followingItems = []; followingNextUrl = nil
        bookmarkTagsGeneration += 1; selectedBookmarkTag = nil; bookmarkTags = []
        tabErrors.removeAll()
        guard isViewLoaded else { return }
        withScrollFilterUpdatesSuppressed {
            syncFilterControls()
            updateActiveListVisibility()
            resetActiveScrollOffsetToTop()
        }
        resetFilterBarForCurrentTab(animated: false)
        fetch(tab: currentTab, reset: true, force: true)
        if currentTab == .bookmark {
            fetchBookmarkTags()
        }
    }

    // MARK: - Build UI

    private func buildCollectionViews() {
        waterfallLayout.delegate = self
        artworkCollectionView.backgroundColor = .clear
        artworkCollectionView.alwaysBounceVertical = true
        artworkCollectionView.dataSource = self
        artworkCollectionView.delegate = self
        let prefetcher = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] indexPath in
                guard let self else { return nil }
                let list = self.activeArtworks
                return list.indices.contains(indexPath.item) ? list[indexPath.item] : nil
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        artworkPrefetcher = prefetcher
        artworkCollectionView.prefetchDataSource = prefetcher
        artworkCollectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        artworkCollectionView.translatesAutoresizingMaskIntoConstraints = false
        artworkRefresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        artworkCollectionView.refreshControl = artworkRefresh
        view.addSubview(artworkCollectionView)

        listLayout.scrollDirection = .vertical
        listLayout.minimumLineSpacing = 12
        listLayout.minimumInteritemSpacing = 12
        listCollectionView.backgroundColor = .clear
        listCollectionView.alwaysBounceVertical = true
        listCollectionView.dataSource = self
        listCollectionView.delegate = self
        listCollectionView.register(
            NativeArtistPreviewCell.self,
            forCellWithReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier
        )
        listCollectionView.register(
            WatchlistSeriesCell.self,
            forCellWithReuseIdentifier: WatchlistSeriesCell.reuseIdentifier
        )
        listCollectionView.translatesAutoresizingMaskIntoConstraints = false
        listRefresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        listCollectionView.refreshControl = listRefresh
        listCollectionView.isHidden = true
        view.addSubview(listCollectionView)

        NSLayoutConstraint.activate([
            artworkCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            artworkCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            artworkCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            artworkCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            listCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            listCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            listCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildHeader() {
        primaryControl.preferredControlHeight = 40
        primaryControl.selectedSegmentIndex = currentTab.rawValue
        primaryControl.apportionsSegmentWidthsByContent = true
        primaryControl.setContentHuggingPriority(.required, for: .horizontal)
        primaryControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        primaryControl.translatesAutoresizingMaskIntoConstraints = false
        primaryControl.addTarget(self, action: #selector(handlePrimaryChanged), for: .valueChanged)

        // 用户决策：收藏/关注页的公开与非公开切换必须使用单层液态玻璃 LiquidGlassSegmentedControl 直达胶囊，严禁改为二级下拉菜单。
        filterControl.preferredControlHeight = 36
        filterControl.apportionsSegmentWidthsByContent = true
        filterControl.setContentHuggingPriority(.required, for: .horizontal)
        filterControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        filterControl.translatesAutoresizingMaskIntoConstraints = false
        filterControl.addTarget(self, action: #selector(handleFilterChanged), for: .valueChanged)

        tagFilterButton.showsMenuAsPrimaryAction = true
        tagFilterButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        tagFilterButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tagFilterButton.translatesAutoresizingMaskIntoConstraints = false

        filterRow.axis = .horizontal
        filterRow.alignment = .center
        filterRow.spacing = 8
        filterRow.clipsToBounds = false
        filterRow.translatesAutoresizingMaskIntoConstraints = false
        filterRow.addArrangedSubview(filterControl)
        filterRow.addArrangedSubview(tagFilterButton)

        filterRowContainer.backgroundColor = .clear
        filterRowContainer.clipsToBounds = false
        filterRowContainer.translatesAutoresizingMaskIntoConstraints = false
        filterRowContainer.addSubview(filterRow)

        headerStack.alignment = .center
        headerStack.spacing = 8
        headerStack.clipsToBounds = false
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerStack.addArrangedSubview(primaryControl)
        headerStack.addArrangedSubview(filterRowContainer)
        headerStack.bringSubviewToFront(primaryControl)
        view.addSubview(headerStack)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            primaryControl.heightAnchor.constraint(equalToConstant: 40),
            filterControl.heightAnchor.constraint(equalToConstant: 36),
            tagFilterButton.heightAnchor.constraint(equalToConstant: 36),

            filterRow.topAnchor.constraint(equalTo: filterRowContainer.topAnchor),
            filterRow.leadingAnchor.constraint(equalTo: filterRowContainer.leadingAnchor),
            filterRow.trailingAnchor.constraint(equalTo: filterRowContainer.trailingAnchor),
            filterRow.bottomAnchor.constraint(equalTo: filterRowContainer.bottomAnchor),

            headerStack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            headerStack.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            headerStack.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 12),
            headerStack.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -12),
        ])
        updateHeaderAxis()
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

        let guestIcon = UIImageView(image: UIImage(systemName: "person.crop.circle.badge.exclamationmark"))
        guestIcon.tintColor = .secondaryLabel
        guestIcon.contentMode = .scaleAspectFit
        guestIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .light)

        guestTitleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        guestTitleLabel.textColor = .label
        guestTitleLabel.textAlignment = .center

        guestSubtitleLabel.font = .systemFont(ofSize: 14)
        guestSubtitleLabel.textColor = .secondaryLabel
        guestSubtitleLabel.textAlignment = .center
        guestSubtitleLabel.numberOfLines = 0

        var loginCfg = UIButton.Configuration.prominentGlass()
        loginCfg.cornerStyle = .capsule
        loginCfg.image = UIImage(systemName: "person.fill")
        loginCfg.imagePadding = 8
        loginCfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 26, bottom: 12, trailing: 26)
        guestLoginButton.configuration = loginCfg
        guestLoginButton.addTarget(self, action: #selector(handleLoginTap), for: .touchUpInside)
        updateGuestCopy()

        guestContainer.axis = .vertical
        guestContainer.alignment = .center
        guestContainer.spacing = 12
        guestContainer.isHidden = true
        guestContainer.translatesAutoresizingMaskIntoConstraints = false
        guestContainer.addArrangedSubview(guestIcon)
        guestContainer.addArrangedSubview(guestTitleLabel)
        guestContainer.addArrangedSubview(guestSubtitleLabel)
        guestContainer.setCustomSpacing(20, after: guestSubtitleLabel)
        guestContainer.addArrangedSubview(guestLoginButton)
        view.addSubview(guestContainer)

        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: safe.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            guestContainer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            guestContainer.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            guestContainer.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            guestContainer.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 96),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func updateGuestCopy() {
        let lang = PixAPRuntime.shared.settings.language
        guestTitleLabel.text = PixAPL10n.text("quick_view_guest_title", language: lang, fallback: "登录后查看收藏与动态")
        guestSubtitleLabel.text = PixAPL10n.text("quick_view_guest_subtitle", language: lang, fallback: "同步你的 Pixiv 收藏、关注画师新作与追更系列")
        var loginCfg = guestLoginButton.configuration ?? UIButton.Configuration.prominentGlass()
        loginCfg.title = PixAPL10n.text("quick_view_login_button", language: lang, fallback: "登录 Pixiv")
        guestLoginButton.configuration = loginCfg
    }

    private func updateHeaderAxis() {
        let safeWidth = view.safeAreaLayoutGuide.layoutFrame.width
        let availableWidth = max(0, (safeWidth > 0 ? safeWidth : view.bounds.width) - 24)
        let primaryWidth = primaryControl.intrinsicContentSize.width
        let filterWidth: CGFloat = {
            guard !filterRowContainer.isHidden else { return 0 }
            let segW = filterControl.intrinsicContentSize.width
            let tagW = tagFilterButton.isHidden ? 0 : (min(tagFilterButton.intrinsicContentSize.width, 160) + filterRow.spacing)
            return segW + tagW + 10
        }()
        let fitsSingleRow = isPad && (availableWidth <= 0 || (primaryWidth + filterWidth) <= availableWidth)
        let axis: NSLayoutConstraint.Axis = fitsSingleRow ? .horizontal : .vertical
        if headerStack.axis != axis {
            headerStack.axis = axis
            headerStack.spacing = fitsSingleRow ? 10 : 6
        }
    }

    private func horizontalSectionInsets(side: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let safe = isViewLoaded ? view.safeAreaInsets : .zero
        let additional = additionalSafeAreaInsets
        // `railInset` is already reflected in `additionalSafeAreaInsets.left` and measured
        // from the physical screen edge, so avoid double-counting it on iPad.
        let systemLeft = max(0, safe.left - additional.left)
        let systemRight = max(0, safe.right - additional.right)
        let leftInset = side + max(systemLeft, additional.left)
        let rightInset = side + systemRight
        return (leftInset, rightInset)
    }

    private func applyLayoutMetrics() {
        guard isViewLoaded else { return }
        let pad = isPad
        let side: CGFloat = pad ? 16 : 12
        let spacing: CGFloat = pad ? 14 : 10
        let targetCols = max(1, config.columns)
        let horizontal = horizontalSectionInsets(side: side)
        let targetInsets = UIEdgeInsets(top: 10, left: horizontal.left, bottom: 20, right: horizontal.right)
        if waterfallLayout.defaultColumns != targetCols
            || waterfallLayout.columnSpacing != spacing
            || waterfallLayout.rowSpacing != spacing
            || waterfallLayout.sectionInsets != targetInsets {
            waterfallLayout.defaultColumns = targetCols
            waterfallLayout.columnSpacing = spacing
            waterfallLayout.rowSpacing = spacing
            waterfallLayout.sectionInsets = targetInsets
            waterfallLayout.invalidateLayout()
        }

        if listLayout.sectionInset != targetInsets {
            listLayout.sectionInset = targetInsets
            listLayout.invalidateLayout()
        }

        let hasSecondRow = headerStack.axis == .vertical && !currentTab.filterTitles.isEmpty
        let topInset: CGFloat = hasSecondRow ? 94 : 52
        withScrollFilterUpdatesSuppressed {
            if abs(artworkCollectionView.contentInset.top - topInset) > 0.5 {
                let wasAtTop = !didApplyInitialArtworkOffset
                    || (artworkCollectionView.window != nil
                        && abs(artworkCollectionView.contentOffset.y + artworkCollectionView.adjustedContentInset.top) < 2)
                artworkCollectionView.contentInset.top = topInset
                artworkCollectionView.verticalScrollIndicatorInsets.top = topInset
                if wasAtTop && artworkCollectionView.window != nil && artworkCollectionView.adjustedContentInset.top > 0 {
                    didApplyInitialArtworkOffset = true
                    artworkCollectionView.setContentOffset(
                        CGPoint(
                            x: -artworkCollectionView.adjustedContentInset.left,
                            y: -artworkCollectionView.adjustedContentInset.top
                        ),
                        animated: false
                    )
                }
            }
            if abs(listCollectionView.contentInset.top - topInset) > 0.5 {
                let wasAtTop = !didApplyInitialListOffset
                    || (listCollectionView.window != nil
                        && abs(listCollectionView.contentOffset.y + listCollectionView.adjustedContentInset.top) < 2)
                listCollectionView.contentInset.top = topInset
                listCollectionView.verticalScrollIndicatorInsets.top = topInset
                if wasAtTop && listCollectionView.window != nil && listCollectionView.adjustedContentInset.top > 0 {
                    didApplyInitialListOffset = true
                    listCollectionView.setContentOffset(
                        CGPoint(
                            x: -listCollectionView.adjustedContentInset.left,
                            y: -listCollectionView.adjustedContentInset.top
                        ),
                        animated: false
                    )
                }
            }
        }
    }

    private func syncFilterControls() {
        suppressControlEvents = true
        defer { suppressControlEvents = false }

        // 用户决策：收藏/关注页的公开与非公开切换必须使用单层液态玻璃 LiquidGlassSegmentedControl 直达胶囊，严禁改为二级下拉菜单。
        let titles = currentTab.filterTitles
        if titles.isEmpty {
            filterBarAnimationToken += 1
            filterRow.layer.removeAllAnimations()
            filterRowContainer.isHidden = true
            filterRow.isHidden = true
            filterRow.alpha = 0
            filterRow.transform = .identity
            filterRow.isUserInteractionEnabled = false
            isFilterBarHidden = true
        } else {
            filterRowContainer.isHidden = false
            let idx = min(max(0, filterIndices[currentTab] ?? 0), titles.count - 1)
            let existing = (0..<filterControl.numberOfSegments).compactMap { filterControl.titleForSegment(at: $0) }
            if existing != titles {
                filterControl.configure(titles: titles, selectedIndex: idx)
            } else {
                filterControl.selectedSegmentIndex = idx
            }
        }

        tagFilterButton.isHidden = currentTab != .bookmark
        if currentTab == .bookmark {
            updateTagFilterButton()
        }
        updateHeaderAxis()
        applyLayoutMetrics()
    }

    private func withScrollFilterUpdatesSuppressed(_ body: () -> Void) {
        scrollFilterUpdateSuppressionDepth += 1
        defer { scrollFilterUpdateSuppressionDepth -= 1 }
        body()
    }

    private func syncFilterScrollAnchor(for scrollView: UIScrollView) {
        let minY = -scrollView.adjustedContentInset.top
        let maxY = max(
            minY,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        )
        let clampedY = min(max(scrollView.contentOffset.y, minY), maxY)
        lastScrollOffsetY = clampedY
        filterScrollAnchorY = clampedY
        filterScrollDirection = 0
    }

    private func resetActiveScrollOffsetToTop() {
        let target = activeScrollView
        let topOffset = CGPoint(x: -target.adjustedContentInset.left, y: -target.adjustedContentInset.top)
        target.setContentOffset(topOffset, animated: false)
        syncFilterScrollAnchor(for: target)
    }

    private func resetFilterBarForCurrentTab(animated: Bool) {
        syncFilterScrollAnchor(for: activeScrollView)
        guard !currentTab.filterTitles.isEmpty else {
            filterBarAnimationToken += 1
            filterRow.layer.removeAllAnimations()
            filterRowContainer.isHidden = true
            filterRow.isHidden = true
            filterRow.alpha = 0
            filterRow.transform = .identity
            filterRow.isUserInteractionEnabled = false
            isFilterBarHidden = true
            return
        }
        filterRowContainer.isHidden = false
        setFilterBarHidden(false, animated: animated, forceApply: true)
    }

    // 用户决策：速览所有含公开/非公开筛选栏的页面（收藏、动态、关注）保持现有位置不变；
    // iPhone 上滑浏览内容时平滑自动隐藏筛选栏，轻微下滑、位于/回到顶部或切换分栏时重新浮现；iPad / Mac 始终常显不动态隐藏。
    private func setFilterBarHidden(_ hidden: Bool, animated: Bool, forceApply: Bool = false) {
        guard !currentTab.filterTitles.isEmpty else { return }
        let effectiveHidden = isPad ? false : hidden
        guard forceApply || effectiveHidden != isFilterBarHidden else { return }
        isFilterBarHidden = effectiveHidden
        filterBarAnimationToken += 1
        let token = filterBarAnimationToken

        let hiddenTransform = CGAffineTransform(translationX: 0, y: -20)
        let revealStartTransform = CGAffineTransform(translationX: 0, y: -18)

        if !effectiveHidden {
            let wasHidden = filterRow.isHidden
            filterRow.isHidden = false
            filterRow.isUserInteractionEnabled = true
            if animated && !UIAccessibility.isReduceMotionEnabled {
                if wasHidden {
                    filterRow.alpha = 0
                    filterRow.transform = revealStartTransform
                }
                UIView.animate(
                    springDuration: 0.34,
                    bounce: 0.12,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.filterRow.alpha = 1
                    self.filterRow.transform = .identity
                }
            } else {
                filterRow.layer.removeAllAnimations()
                filterRow.alpha = 1
                filterRow.transform = .identity
            }
        } else {
            filterRow.isUserInteractionEnabled = false
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(
                    springDuration: 0.30,
                    bounce: 0.0,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.filterRow.alpha = 0
                    self.filterRow.transform = hiddenTransform
                } completion: { _ in
                    guard self.filterBarAnimationToken == token else { return }
                    if self.isFilterBarHidden || !self.currentTab.hasFilterBar {
                        self.filterRow.isHidden = true
                    }
                }
            } else {
                filterRow.layer.removeAllAnimations()
                filterRow.alpha = 0
                filterRow.transform = hiddenTransform
                filterRow.isHidden = true
            }
        }
    }

    private func updateFilterBarForScroll(_ scrollView: UIScrollView) {
        guard !isPad,
              scrollFilterUpdateSuppressionDepth == 0,
              loggedIn,
              currentTab.hasFilterBar,
              scrollView.bounds.height > 0 else {
            return
        }

        let y = scrollView.contentOffset.y
        let minY = -scrollView.adjustedContentInset.top
        let maxY = max(
            minY,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        )
        let scrollableRange = maxY - minY

        // Short lists that do not meaningfully exceed the viewport keep the filter bar visible.
        if scrollableRange <= 60 {
            lastScrollOffsetY = minY
            filterScrollAnchorY = minY
            filterScrollDirection = 0
            setFilterBarHidden(false, animated: true)
            return
        }

        // Pull-to-refresh or near top: always reveal and reset anchor.
        let isPullRefreshing = scrollView.refreshControl?.isRefreshing == true
        if y <= minY + 24 || (isPullRefreshing && y <= minY + 64) {
            let clampedY = max(y, minY)
            lastScrollOffsetY = clampedY
            filterScrollAnchorY = clampedY
            filterScrollDirection = 0
            setFilterBarHidden(false, animated: true)
            return
        }

        // Bottom rubber-band bounce: pin anchor to maxY so bounce-back never falsely triggers reveal/jitter.
        if y >= maxY - 4 {
            lastScrollOffsetY = maxY
            filterScrollAnchorY = maxY
            filterScrollDirection = 0
            return
        }

        let step = y - lastScrollOffsetY
        lastScrollOffsetY = y

        // 用户决策：速览所有页的公开/非公开筛选器上滑浏览自动隐藏，轻微下滑或回到顶部时重新浮现。
        if step > 0.2 {
            if filterScrollDirection != 1 {
                filterScrollDirection = 1
                filterScrollAnchorY = y - step
            }
            if y - filterScrollAnchorY > 18, y > minY + 48 {
                filterScrollAnchorY = y
                setFilterBarHidden(true, animated: true)
            }
        } else if step < -0.2 {
            if filterScrollDirection != -1 {
                filterScrollDirection = -1
                filterScrollAnchorY = y - step
            }
            if filterScrollAnchorY - y > 10, y < maxY - 12 {
                filterScrollAnchorY = y
                setFilterBarHidden(false, animated: true)
            }
        }
    }

    private func updateTagFilterButton() {
        let lang = PixAPRuntime.shared.settings.language
        let active = selectedBookmarkTag != nil
        var cfg = active ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: "tag",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        cfg.title = selectedBookmarkTag ?? PixAPL10n.text("tag", language: lang, fallback: "标签")
        cfg.titleLineBreakMode = .byTruncatingTail
        cfg.imagePadding = 5
        cfg.baseForegroundColor = active ? .white : .label
        if active { cfg.baseBackgroundColor = view.tintColor }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 11, bottom: 6, trailing: 11)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .medium)
            return out
        }
        tagFilterButton.configuration = cfg
        tagFilterButton.applyLiquidGlassButtonStyle()

        var actions: [UIAction] = [
            UIAction(
                title: PixAPL10n.text("all_tags", language: lang, fallback: "全部标签"),
                state: selectedBookmarkTag == nil ? .on : .off
            ) { [weak self] _ in
                guard let self, self.selectedBookmarkTag != nil else { return }
                PixAPHaptics.selection()
                self.withScrollFilterUpdatesSuppressed {
                    self.selectedBookmarkTag = nil
                    self.updateTagFilterButton()
                    self.updateHeaderAxis()
                    self.applyLayoutMetrics()
                    self.bookmarkNextUrl = nil
                    if !self.hydrateSnapshotIfAvailable(for: .bookmark) {
                        self.bookmarkItems = []
                    }
                    self.updateActiveListVisibility()
                    self.resetActiveScrollOffsetToTop()
                }
                self.resetFilterBarForCurrentTab(animated: true)
                self.fetch(tab: .bookmark, reset: true)
            },
        ]
        for tag in bookmarkTags.prefix(40) {
            actions.append(
                UIAction(
                    title: "#\(tag.name) (\(tag.count))",
                    state: selectedBookmarkTag == tag.name ? .on : .off
                ) { [weak self] _ in
                    guard let self else { return }
                    PixAPHaptics.selection()
                    self.withScrollFilterUpdatesSuppressed {
                        self.selectedBookmarkTag = tag.name
                        self.updateTagFilterButton()
                        self.updateHeaderAxis()
                        self.applyLayoutMetrics()
                        self.bookmarkNextUrl = nil
                        self.bookmarkItems = []
                        self.updateActiveListVisibility()
                        self.resetActiveScrollOffsetToTop()
                    }
                    self.resetFilterBarForCurrentTab(animated: true)
                    self.fetch(tab: .bookmark, reset: true)
                }
            )
        }
        tagFilterButton.menu = UIMenu(
            title: PixAPL10n.text("bookmark_tag_filter_title", language: lang, fallback: "按收藏标签筛选"),
            children: actions
        )
    }

    private func updateActiveListVisibility() {
        let wasHeaderHidden = headerStack.isHidden
        headerStack.isHidden = !loggedIn
        guestContainer.isHidden = loggedIn
        if !loggedIn {
            artworkCollectionView.isHidden = true
            listCollectionView.isHidden = true
            artworkCollectionView.scrollsToTop = false
            listCollectionView.scrollsToTop = false
            emptyLabel.isHidden = true
            errorStateView.hide()
            loadingIndicator.stopAnimating()
            return
        }
        let isArtworkTab = (currentTab == .bookmark || currentTab == .activity)
        artworkCollectionView.isHidden = !isArtworkTab
        listCollectionView.isHidden = isArtworkTab
        artworkCollectionView.scrollsToTop = isArtworkTab
        listCollectionView.scrollsToTop = !isArtworkTab
        if isArtworkTab {
            waterfallLayout.defaultColumns = max(1, config.columns)
            waterfallLayout.invalidateLayout()
            artworkCollectionView.reloadData()
        } else {
            listCollectionView.reloadData()
        }
        updateEmptyState()
        if scrollFilterUpdateSuppressionDepth == 0 {
            if wasHeaderHidden {
                resetFilterBarForCurrentTab(animated: false)
            } else if isCurrentTabEmpty(), !currentTab.filterTitles.isEmpty {
                setFilterBarHidden(false, animated: true)
            }
        }
    }

    private func updateEmptyState() {
        guard loggedIn else {
            loadingIndicator.stopAnimating()
            emptyLabel.isHidden = true
            errorStateView.hide()
            return
        }
        let isLoading = loadingTabs.contains(currentTab)
        let isEmpty = isCurrentTabEmpty()
        if isLoading && isEmpty {
            loadingIndicator.startAnimating()
            emptyLabel.isHidden = true
            errorStateView.hide()
            return
        }
        loadingIndicator.stopAnimating()
        if isEmpty, let err = tabErrors[currentTab] {
            emptyLabel.isHidden = true
            let tab = currentTab
            errorStateView.show(message: err) { [weak self] in
                self?.fetch(tab: tab, reset: true, force: true)
            }
            return
        }
        errorStateView.hide()
        let lang = PixAPRuntime.shared.settings.language
        let message: String
        switch currentTab {
        case .bookmark:
            if let selectedTag = selectedBookmarkTag {
                message = String(
                    format: PixAPL10n.text("quick_view_empty_bookmark_tag_format", language: lang, fallback: "标签 #%@ 下暂无收藏"),
                    selectedTag
                )
            } else {
                message = PixAPL10n.text("quick_view_empty_bookmark", language: lang, fallback: "暂无收藏作品")
            }
        case .activity:
            message = PixAPL10n.text("quick_view_empty_activity", language: lang, fallback: "关注的画师还没有新动态")
        case .watchlist:
            message = PixAPL10n.text("quick_view_empty_watchlist", language: lang, fallback: "还没有追更中的漫画系列")
        case .following:
            message = PixAPL10n.text("quick_view_empty_following", language: lang, fallback: "暂无关注的画师")
        }
        emptyLabel.text = message
        emptyLabel.isHidden = !isEmpty
    }

    // MARK: - Actions

    @objc private func handlePrimaryChanged() {
        guard !suppressControlEvents else { return }
        PixAPHaptics.selection()
        guard let next = SubTab(rawValue: primaryControl.selectedSegmentIndex) else { return }
        if next == currentTab {
            scrollToTop()
            return
        }
        withScrollFilterUpdatesSuppressed {
            currentTab = next
            syncFilterControls()
            if !loadedTabs.contains(next) && isTabEmpty(next) {
                hydrateSnapshotIfAvailable(for: next)
            }
            updateActiveListVisibility()
            resetActiveScrollOffsetToTop()
        }
        resetFilterBarForCurrentTab(animated: true)
        if !loadedTabs.contains(next) && !loadingTabs.contains(next) {
            fetch(tab: next, reset: true)
            if next == .bookmark { fetchBookmarkTags() }
        }
    }

    @objc private func handleFilterChanged() {
        guard !suppressControlEvents else { return }
        PixAPHaptics.selection()
        withScrollFilterUpdatesSuppressed {
            filterIndices[currentTab] = filterControl.selectedSegmentIndex
            if currentTab == .bookmark {
                selectedBookmarkTag = nil
                bookmarkTags = []
                updateTagFilterButton()
                updateHeaderAxis()
                applyLayoutMetrics()
                fetchBookmarkTags()
            }
            clearCursor(for: currentTab)
            if !hydrateSnapshotIfAvailable(for: currentTab) {
                clearItems(for: currentTab)
            }
            updateActiveListVisibility()
            resetActiveScrollOffsetToTop()
        }
        resetFilterBarForCurrentTab(animated: true)
        fetch(tab: currentTab, reset: true, force: true)
    }

    @objc func handleRefresh() {
        fetch(tab: currentTab, reset: true, force: true)
        if currentTab == .bookmark {
            fetchBookmarkTags()
        }
    }

    @objc private func handleLoginTap() {
        onRequestLogin?()
    }

    // MARK: - Networking

    private func fetchBookmarkTags() {
        bookmarkTagsGeneration += 1
        let gen = bookmarkTagsGeneration
        let restrict = SubTab.bookmark.restrictKey(for: filterIndices[.bookmark] ?? 0)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let tags = await NativeCoreService.shared.fetchQuickViewBookmarkTags(restrict: restrict)
            let currentRestrict = SubTab.bookmark.restrictKey(for: self.filterIndices[.bookmark] ?? 0)
            guard self.bookmarkTagsGeneration == gen, currentRestrict == restrict else { return }
            self.bookmarkTags = tags
            if self.currentTab == .bookmark {
                self.updateTagFilterButton()
            }
        }
    }

    private func fetch(tab: SubTab, reset: Bool, force: Bool = false) {
        let nextCursor: String? = {
            switch tab {
            case .bookmark: return bookmarkNextUrl
            case .activity: return activityNextUrl
            case .watchlist: return watchlistNextUrl
            case .following: return followingNextUrl
            }
        }()
        if !reset && (loadingTabs.contains(tab) || nextCursor == nil) { return }

        loadingTabs.insert(tab)
        let token = (requestTokens[tab] ?? 0) + 1
        requestTokens[tab] = token

        if reset {
            if tab == .bookmark || tab == .activity {
                artworkPrefetcher?.cancelAll()
            }
            tabErrors[tab] = nil
            if tab == currentTab {
                updateEmptyState()
            }
        }

        let restrict = tab.restrictKey(for: filterIndices[tab] ?? 0)
        let tag = tab == .bookmark ? selectedBookmarkTag : nil
        let cacheSlot = diskCacheSlot(for: tab, restrict: restrict, tag: tag)
        let cursor = reset ? nil : nextCursor
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let requestDiskScope = NativeFeedDiskCache.diskScopeKey(for: requestScope)

        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await NativeCoreService.shared.fetchQuickView(
                tab: tab.quickViewTab,
                restrict: restrict,
                tag: tag,
                nextUrl: cursor
            )
            guard self.requestTokens[tab] == token else { return }
            self.loadingTabs.remove(tab)
            if self.currentTab == tab {
                self.artworkRefresh.endRefreshing()
                self.listRefresh.endRefreshing()
            }
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else {
                if self.currentTab == tab { self.updateEmptyState() }
                return
            }

            if let err = snapshot.error {
                if self.isTabEmpty(tab) {
                    self.tabErrors[tab] = err
                } else if self.currentTab == tab {
                    NativeHUD.showError(err)
                }
                if self.currentTab == tab {
                    self.updateEmptyState()
                }
                return
            }

            self.tabErrors[tab] = nil
            self.loadedTabs.insert(tab)
            self.loggedIn = snapshot.loggedIn
            self.config = self.liveDisplayConfig()
            guard snapshot.loggedIn else {
                self.clearDiskSnapshots()
                self.bookmarkTagsGeneration += 1
                self.selectedBookmarkTag = nil
                self.bookmarkTags = []
                self.bookmarkItems = []
                self.activityItems = []
                self.watchlistItems = []
                self.followingItems = []
                self.updateActiveListVisibility()
                return
            }

            var appendedArtworkCount = 0
            var oldArtworkCount = 0
            var appendedListCount = 0
            var oldListCount = 0
            switch tab {
            case .bookmark:
                self.bookmarkNextUrl = snapshot.nextUrl
                if reset {
                    self.bookmarkItems = snapshot.artworks
                } else {
                    oldArtworkCount = self.bookmarkItems.count
                    let seen = Set(self.bookmarkItems.map(\.id))
                    let added = snapshot.artworks.filter { !seen.contains($0.id) }
                    appendedArtworkCount = added.count
                    self.bookmarkItems.append(contentsOf: added)
                }
            case .activity:
                self.activityNextUrl = snapshot.nextUrl
                if reset {
                    self.activityItems = snapshot.artworks
                } else {
                    oldArtworkCount = self.activityItems.count
                    let seen = Set(self.activityItems.map(\.id))
                    let added = snapshot.artworks.filter { !seen.contains($0.id) }
                    appendedArtworkCount = added.count
                    self.activityItems.append(contentsOf: added)
                }
            case .watchlist:
                self.watchlistNextUrl = snapshot.nextUrl
                if reset {
                    self.watchlistItems = snapshot.series
                } else {
                    oldListCount = self.watchlistItems.count
                    let seen = Set(self.watchlistItems.map(\.id))
                    let added = snapshot.series.filter { !seen.contains($0.id) }
                    appendedListCount = added.count
                    self.watchlistItems.append(contentsOf: added)
                }
                self.refreshWatchlistNsfwHintsFromCache(for: snapshot.series)
            case .following:
                self.followingNextUrl = snapshot.nextUrl
                if reset {
                    self.followingItems = snapshot.users
                } else {
                    oldListCount = self.followingItems.count
                    let seen = Set(self.followingItems.map(\.id))
                    let added = snapshot.users.filter { !seen.contains($0.id) }
                    appendedListCount = added.count
                    self.followingItems.append(contentsOf: added)
                }
            }

            if reset, let cacheSlot {
                self.saveDiskSnapshot(tab: tab, slot: cacheSlot, scopeKey: requestDiskScope)
            }

            if self.currentTab == tab {
                if reset {
                    self.updateActiveListVisibility()
                } else if tab == .bookmark || tab == .activity {
                    let targetColumns = max(1, self.config.columns)
                    let columnsChanged = self.waterfallLayout.defaultColumns != targetColumns
                    self.waterfallLayout.defaultColumns = targetColumns
                    if !columnsChanged,
                       appendedArtworkCount > 0,
                       oldArtworkCount > 0,
                       self.artworkCollectionView.numberOfItems(inSection: 0) == oldArtworkCount {
                        let newPaths = (oldArtworkCount..<(oldArtworkCount + appendedArtworkCount)).map {
                            IndexPath(item: $0, section: 0)
                        }
                        UIView.performWithoutAnimation {
                            self.waterfallLayout.markNextUpdateAsPureTailAppend()
                            self.artworkCollectionView.performBatchUpdates {
                                self.artworkCollectionView.insertItems(at: newPaths)
                            }
                        }
                    } else if appendedArtworkCount > 0 || columnsChanged {
                        self.waterfallLayout.invalidateLayout()
                        self.artworkCollectionView.reloadData()
                    }
                } else if appendedListCount > 0 {
                    if oldListCount > 0,
                       self.listCollectionView.numberOfItems(inSection: 0) == oldListCount {
                        let newPaths = (oldListCount..<(oldListCount + appendedListCount)).map {
                            IndexPath(item: $0, section: 0)
                        }
                        UIView.performWithoutAnimation {
                            self.listCollectionView.performBatchUpdates {
                                self.listCollectionView.insertItems(at: newPaths)
                            }
                        }
                    } else {
                        self.listCollectionView.reloadData()
                    }
                }
                if (tab == .bookmark || tab == .activity), self.activeArtistZoomID == nil {
                    self.activePager?.updateItems(self.activeArtworks)
                }
            }
        }
    }

    // MARK: - Local Disk Snapshot Hydration & Persistence

    // 用户决策：QuickView 冷启必须保留 NativeFeedDiskCache 本地磁盘快照水合，先秒开展示再静默刷新，严禁重构时误删。
    private func diskCacheSlot(for tab: SubTab, restrict: String, tag: String?) -> String? {
        switch tab {
        case .activity:
            return restrict == "all" ? "quickview_follow" : "quickview_follow_\(restrict)"
        case .bookmark:
            guard tag == nil else { return nil }
            return restrict == "private" ? "quickview_bookmark_private" : "quickview_bookmark_public"
        case .watchlist:
            return "quickview_watchlist"
        case .following:
            return restrict == "private" ? "quickview_following_private" : "quickview_following_public"
        }
    }

    @discardableResult
    private func hydrateSnapshotIfAvailable(for tab: SubTab) -> Bool {
        guard !PixAPRuntime.shared.isDemoMode else { return false }
        let restrict = tab.restrictKey(for: filterIndices[tab] ?? 0)
        let tag = tab == .bookmark ? selectedBookmarkTag : nil
        guard let slot = diskCacheSlot(for: tab, restrict: restrict, tag: tag),
              let cached = NativeFeedDiskCache.load(QuickViewDiskSnapshot.self, slot: slot) else {
            return false
        }

        // 用户决策：QuickView 冷启保留磁盘快照水合，仅显示配置与列数实时按当前容器尺寸计算，避免旧方向缓存覆写列数。
        config = liveDisplayConfig()

        switch tab {
        case .bookmark:
            guard let items = cached.artworks, !items.isEmpty else { return false }
            bookmarkItems = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: items)
        case .activity:
            guard let items = cached.artworks, !items.isEmpty else { return false }
            activityItems = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: items)
        case .watchlist:
            guard let items = cached.series, !items.isEmpty else { return false }
            watchlistItems = items.map { $0.toModel() }
            refreshWatchlistNsfwHintsFromCache(for: watchlistItems)
        case .following:
            guard let items = cached.users, !items.isEmpty else { return false }
            followingItems = items.map { $0.toModel() }
        }
        loggedIn = true
        return true
    }

    private func saveDiskSnapshot(tab: SubTab, slot: String, scopeKey: String? = nil) {
        guard !PixAPRuntime.shared.isDemoMode else { return }
        let payload: QuickViewDiskSnapshot
        switch tab {
        case .bookmark:
            guard !bookmarkItems.isEmpty else {
                removeDiskSnapshot(slot: slot)
                return
            }
            payload = QuickViewDiskSnapshot(artworks: bookmarkItems, series: nil, users: nil, config: config)
        case .activity:
            guard !activityItems.isEmpty else {
                removeDiskSnapshot(slot: slot)
                return
            }
            payload = QuickViewDiskSnapshot(artworks: activityItems, series: nil, users: nil, config: config)
        case .watchlist:
            guard !watchlistItems.isEmpty else {
                removeDiskSnapshot(slot: slot)
                return
            }
            payload = QuickViewDiskSnapshot(
                artworks: nil,
                series: watchlistItems.map(CachedWatchlistSeriesItem.init(item:)),
                users: nil,
                config: config
            )
        case .following:
            guard !followingItems.isEmpty else {
                removeDiskSnapshot(slot: slot)
                return
            }
            payload = QuickViewDiskSnapshot(
                artworks: nil,
                series: nil,
                users: followingItems.map(CachedUserPreviewItem.init(item:)),
                config: config
            )
        }
        NativeFeedDiskCache.save(payload, slot: slot, scopeKey: scopeKey)
    }

    private func removeDiskSnapshot(slot: String) {
        NativeFeedDiskCache.remove(slot: slot)
    }

    private func clearDiskSnapshots() {
        NativeFeedDiskCache.removeAll(slots: Self.allDiskCacheSlots)
    }

    private func clearCursor(for tab: SubTab) {
        switch tab {
        case .bookmark: bookmarkNextUrl = nil
        case .activity: activityNextUrl = nil
        case .watchlist: watchlistNextUrl = nil
        case .following: followingNextUrl = nil
        }
    }

    private func clearItems(for tab: SubTab) {
        switch tab {
        case .bookmark: bookmarkItems = []
        case .activity: activityItems = []
        case .watchlist: watchlistItems = []
        case .following: followingItems = []
        }
    }

    private func isTabEmpty(_ tab: SubTab) -> Bool {
        switch tab {
        case .bookmark: return bookmarkItems.isEmpty
        case .activity: return activityItems.isEmpty
        case .watchlist: return watchlistItems.isEmpty
        case .following: return followingItems.isEmpty
        }
    }

    private func isCurrentTabEmpty() -> Bool {
        isTabEmpty(currentTab)
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if collectionView === artworkCollectionView {
            return activeArtworks.count
        }
        return currentTab == .watchlist ? watchlistItems.count : followingItems.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if collectionView === artworkCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
                for: indexPath
            )
            let items = activeArtworks
            guard let artworkCell = cell as? ArtworkGridCell, items.indices.contains(indexPath.item) else {
                return cell
            }
            let item = items[indexPath.item]
            artworkCell.configure(
                with: item,
                config: config,
                onToggleBookmark: { [weak self] in
                    self?.toggleBookmark(id: item.id)
                },
                onPrivateBookmark: { [weak self] in
                    self?.toggleBookmark(id: item.id, isPrivate: true, showPrivateTip: true)
                }
            )
            return artworkCell
        }

        if currentTab == .watchlist {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: WatchlistSeriesCell.reuseIdentifier,
                for: indexPath
            )
            if let seriesCell = cell as? WatchlistSeriesCell, watchlistItems.indices.contains(indexPath.item) {
                let series = watchlistItems[indexPath.item]
                seriesCell.configure(
                    with: series,
                    nsfwMode: config.effectiveNsfwMode,
                    isNsfw: isWatchlistSeriesNsfw(series)
                )
                seriesCell.onViewLatest = { [weak self] in
                    guard let self, series.latestContentId > 0 else { return }
                    self.openLatestArtwork(id: series.latestContentId, fallbackSeries: series)
                }
            }
            return cell
        }

        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier,
            for: indexPath
        )
        guard let artistCell = cell as? NativeArtistPreviewCell, followingItems.indices.contains(indexPath.item) else {
            return cell
        }
        let artist = followingItems[indexPath.item]
        artistCell.configure(with: artist, nsfwMode: config.effectiveNsfwMode)
        artistCell.onTapArtist = { [weak self] in
            self?.openArtistProfile(artist)
        }
        artistCell.onToggleFollow = { [weak self] in
            self?.toggleFollowArtist(userId: artist.id, forcePrivate: false)
        }
        artistCell.onTogglePrivateFollow = { [weak self] _ in
            self?.toggleFollowArtist(userId: artist.id, forcePrivate: true)
        }
        artistCell.onTapArtwork = { [weak self] artIndex, _ in
            self?.openArtistPreviewPager(artist: artist, initialIndex: artIndex)
        }
        return artistCell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if collectionView === artworkCollectionView {
            let items = activeArtworks
            guard items.indices.contains(indexPath.item) else { return }
            activeArtistZoomID = nil
            let pager = ArtworkPagerViewController(
                items: items,
                initialIndex: indexPath.item,
                nsfwMode: config.effectiveNsfwMode,
                zoomSource: self
            )
            pager.onBookmarkChanged = { [weak self] id, bookmarked in
                self?.applyBookmarkState(id: id, isBookmarked: bookmarked, animated: false)
            }
            pager.modalPresentationStyle = .fullScreen
            let options = pager.makeZoomOptions()
            pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
                guard let self, let pager else { return nil }
                return self.sourceImageView(forArtworkID: pager.currentArtworkID)
            }
            activePager = pager
            present(pager, animated: true)
        } else if currentTab == .watchlist, watchlistItems.indices.contains(indexPath.item) {
            let series = watchlistItems[indexPath.item]
            let detail = NativeSeriesDetailViewController(
                seriesId: series.id,
                initialTitle: series.title
            )
            let nav = UINavigationController(rootViewController: detail)
            nav.modalPresentationStyle = .fullScreen
            nav.enableSystemEdgeSwipeBack()
            present(nav, animated: true)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard collectionView === artworkCollectionView else { return macListContextMenuConfiguration(for: collectionView, at: indexPath) }
        let items = activeArtworks
        guard items.indices.contains(indexPath.item) else { return nil }
        let item = items[indexPath.item]
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onBookmark: { [weak self] isPrivate in
                self?.toggleBookmark(id: item.id, isPrivate: isPrivate, showPrivateTip: isPrivate)
            },
            onMuteWork: { [weak self] in
                Task {
                    await NativeCoreService.shared.muteWork(id: item.id)
                }
                self?.removeArtwork(id: item.id)
            },
            onMuteAuthor: { [weak self] in
                Task {
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                }
                guard let self else { return }
                self.activityItems.removeAll { $0.authorId == item.authorId }
                self.bookmarkItems.removeAll { $0.authorId == item.authorId }
                self.artworkCollectionView.reloadData()
                self.activePager?.updateItems(self.activeArtworks)
                self.syncDiskSnapshotForCurrentArtworkTab()
                self.updateEmptyState()
                if self.isCurrentTabEmpty(), !self.currentTab.filterTitles.isEmpty {
                    self.setFilterBarHidden(false, animated: true)
                }
            }
        )
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === activeScrollView else { return }
        syncFilterScrollAnchor(for: scrollView)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === activeScrollView else { return }

        updateFilterBarForScroll(scrollView)

        guard !loadingTabs.contains(currentTab) else { return }
        let hasMore: Bool = {
            switch currentTab {
            case .bookmark: return bookmarkNextUrl != nil
            case .activity: return activityNextUrl != nil
            case .watchlist: return watchlistNextUrl != nil
            case .following: return followingNextUrl != nil
            }
        }()
        guard hasMore else { return }
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        guard remaining < 650 else { return }
        fetch(tab: currentTab, reset: false)
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        guard scrollView === activeScrollView else { return }
        syncFilterScrollAnchor(for: scrollView)
        if !currentTab.filterTitles.isEmpty {
            setFilterBarHidden(false, animated: true)
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === activeScrollView else { return }
        syncFilterScrollAnchor(for: scrollView)
        let minY = -scrollView.adjustedContentInset.top
        if scrollView.contentOffset.y <= minY + 24, !currentTab.filterTitles.isEmpty {
            setFilterBarHidden(false, animated: true)
        }
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        let items = activeArtworks
        guard items.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(
            for: items[indexPath.item],
            width: width,
            pureImageMode: config.pureImageMode
        )
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        let cvSize = artworkCollectionView.bounds.size
        let liveSize = (cvSize.width > 1 && cvSize.height > 1)
            ? cvSize
            : ((view.bounds.width > 1 && view.bounds.height > 1) ? view.bounds.size : view.window?.bounds.size)
        let live = NativeCoreService.shared.currentDisplayConfig(containerSize: liveSize)
        if config.columns != live.columns {
            config = live
        }
        return max(1, live.columns)
    }

    // MARK: - ArtworkZoomSourceProviding (一镜到底)

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        if let artistID = activeArtistZoomID,
           let idx = followingItems.firstIndex(where: { $0.id == artistID }),
           let cell = listCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? NativeArtistPreviewCell {
            return cell.transitionImageView(forArtworkID: id)
        }
        let items = activeArtworks
        guard let itemIndex = items.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: itemIndex, section: 0)
        if let cell = artworkCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        artworkCollectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        artworkCollectionView.layoutIfNeeded()
        return (artworkCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        guard activeArtistZoomID == nil else { return }
        if currentTab == .bookmark || currentTab == .activity {
            fetch(tab: currentTab, reset: false)
        }
    }

    // MARK: - Helpers

    @objc private func handleIllustBookmarkDidChange(_ notification: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: notification) else { return }
        applyBookmarkState(id: event.illustId, isBookmarked: event.isBookmarked, animated: false)
    }

    private func toggleBookmark(id: Int, isPrivate: Bool = false, showPrivateTip: Bool = false) {
        let items = activeArtworks
        guard let activeIndex = items.firstIndex(where: { $0.id == id }) else { return }
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot, previous = items[activeIndex].isBookmarked
        let ticket = bookmarkSync.beginLocalRequest(id: id, baseline: previous)
        applyBookmarkState(id: id, isBookmarked: isPrivate ? true : !previous, animated: true)
        PixAPHaptics.impact(.light)
        FeedBookmarkSyncTracker.commitMutation(id: id, previousBookmarked: previous, isPrivate: isPrivate ? true : nil, showPrivateTip: showPrivateTip, requestScope: scope) { [weak self] actual in
            guard let self else { return }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: actual)
            guard decision.shouldApply else { return }
            self.applyBookmarkState(id: id, isBookmarked: decision.targetState, animated: false)
            if decision.showError { NativeHUD.showError(PixAPL10n.text("failed", language: PixAPRuntime.shared.settings.language, fallback: "操作失败")) }
        }
    }

    private func applyBookmarkState(id: Int, isBookmarked: Bool, animated: Bool = false) {
        _ = FeedBookmarkSyncTracker.patch(items: &bookmarkItems, id: id, isBookmarked: isBookmarked, collectionView: currentTab == .bookmark ? artworkCollectionView : nil, animated: animated)
        _ = FeedBookmarkSyncTracker.patch(items: &activityItems, id: id, isBookmarked: isBookmarked, collectionView: currentTab == .activity ? artworkCollectionView : nil, animated: animated)
        FeedBookmarkSyncTracker.patchArtistPreviews(&followingItems, id: id, isBookmarked: isBookmarked)
        if activeArtistZoomID == nil { activePager?.updateItems(activeArtworks) }
    }

    private func syncDiskSnapshotForCurrentArtworkTab() {
        guard currentTab == .bookmark || currentTab == .activity else { return }
        let restrict = currentTab.restrictKey(for: filterIndices[currentTab] ?? 0)
        let tag = currentTab == .bookmark ? selectedBookmarkTag : nil
        if let slot = diskCacheSlot(for: currentTab, restrict: restrict, tag: tag) {
            saveDiskSnapshot(tab: currentTab, slot: slot)
        }
    }

    private func removeArtwork(id: Int) {
        if currentTab == .activity {
            activityItems.removeAll { $0.id == id }
        } else {
            bookmarkItems.removeAll { $0.id == id }
        }
        artworkCollectionView.reloadData()
        if activeArtistZoomID == nil {
            activePager?.updateItems(activeArtworks)
        }
        syncDiskSnapshotForCurrentArtworkTab()
        updateEmptyState()
        if isCurrentTabEmpty(), !currentTab.filterTitles.isEmpty {
            setFilterBarHidden(false, animated: true)
        }
    }

    func openArtistProfile(_ artist: UserPreviewItem) {
        let profileVC = UserProfileViewController(
            userId: artist.id,
            initialName: artist.name,
            initialAvatarPath: artist.avatarPath,
            initialAvatarUrl: artist.avatarUrl
        )
        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
    func selectDemoSubTab(_ index: Int) {
        loadViewIfNeeded()
        guard let next = SubTab(rawValue: index) else { return }
        withScrollFilterUpdatesSuppressed {
            primaryControl.selectedSegmentIndex = index
            currentTab = next
            syncFilterControls()
            updateActiveListVisibility()
            resetActiveScrollOffsetToTop()
        }
        resetFilterBarForCurrentTab(animated: false)
        fetch(tab: next, reset: true, force: true)
    }
    #endif

    private func isWatchlistSeriesNsfw(_ item: WatchlistSeriesItem) -> Bool {
        if let cached = watchlistNsfwBySeriesId[item.id] {
            return cached
        }
        let lowerTitle = item.title.lowercased()
        if lowerTitle.contains("r-18") || lowerTitle.contains("r-18g") || lowerTitle.contains("18禁") {
            return true
        }
        if let regex = Self.watchlistR18Regex {
            let nsTitle = item.title as NSString
            if regex.firstMatch(in: item.title, range: NSRange(location: 0, length: nsTitle.length)) != nil {
                return true
            }
        }
        if let url = item.coverUrl?.lowercased(), url.contains("limit_r18") {
            return true
        }
        return false
    }

    private func refreshWatchlistNsfwHintsFromCache(for items: [WatchlistSeriesItem]) {
        let candidates = items.filter { $0.latestContentId > 0 && watchlistNsfwBySeriesId[$0.id] == nil }
        guard !candidates.isEmpty else { return }
        Task { @MainActor [weak self] in
            var updates: [Int: Bool] = [:]
            for item in candidates {
                if let cached = await PixAPRuntime.shared.api.cachedIllust(id: item.latestContentId),
                   cached.isNsfw || cached.xRestrict > 0 {
                    updates[item.id] = true
                }
            }
            guard let self, !updates.isEmpty else { return }
            for (seriesId, flagged) in updates {
                self.watchlistNsfwBySeriesId[seriesId] = flagged
            }
            if self.currentTab == .watchlist && self.isViewLoaded {
                self.listCollectionView.reloadData()
            }
        }
    }

    private func openLatestArtwork(id: Int, fallbackSeries: WatchlistSeriesItem) {
        let card = ArtworkCardItem(
            id: id,
            title: fallbackSeries.title,
            authorName: fallbackSeries.authorName,
            authorId: fallbackSeries.userId,
            imagePath: fallbackSeries.coverPath,
            imageUrl: fallbackSeries.coverUrl,
            width: 800,
            height: 1000,
            pageCount: 1,
            isBookmarked: false,
            isAI: false,
            isUgoira: false,
            isMuted: false,
            isNsfw: isWatchlistSeriesNsfw(fallbackSeries),
            tags: []
        )
        let pager = ArtworkPagerViewController(
            items: [card],
            initialIndex: 0,
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: nil
        )
        pager.modalPresentationStyle = .fullScreen
        activePager = pager
        present(pager, animated: true)
    }

    private func toggleFollowArtist(userId: Int, forcePrivate: Bool = false) {
        guard let index = followingItems.firstIndex(where: { $0.id == userId }) else { return }
        let previousFollowed = followingItems[index].isFollowed
        let next = forcePrivate ? true : !previousFollowed
        followingItems[index].isFollowed = next
        listCollectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await NativeCoreService.shared.followAuthorWithResult(
                id: userId,
                follow: next,
                isPrivate: forcePrivate
            )
            if !ok {
                if let idx = self.followingItems.firstIndex(where: { $0.id == userId }) {
                    self.followingItems[idx].isFollowed = previousFollowed
                    self.listCollectionView.reloadItems(at: [IndexPath(item: idx, section: 0)])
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
}

extension QuickViewViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let pad = isPad
        let side: CGFloat = pad ? 16 : 12
        let spacing: CGFloat = 12
        let horizontal = horizontalSectionInsets(side: side)
        let rawWidth = max(200, collectionView.bounds.width - horizontal.left - horizontal.right)
        let cols = CGFloat(max(1, Int(ceil(rawWidth / 600.0))))
        let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
        let height: CGFloat = currentTab == .watchlist
            ? 136
            : NativeArtistPreviewCell.preferredHeight(forWidth: cardWidth)
        return CGSize(width: cardWidth, height: height)
    }
}
